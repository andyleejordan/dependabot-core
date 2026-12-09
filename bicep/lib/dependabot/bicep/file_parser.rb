# typed: strong
# frozen_string_literal: true

require "sorbet-runtime"
require "dependabot/dependency"
require "dependabot/ecosystem"
require "dependabot/file_parsers"
require "dependabot/file_parsers/base"
require "dependabot/file_parsers/base/dependency_set"
require "dependabot/bicep/cli_runner"
require "dependabot/bicep/file_fetcher"
require "dependabot/bicep/package_manager"
require "dependabot/bicep/workspace"

module Dependabot
  module Bicep
    class FileParser < Dependabot::FileParsers::Base
      extend T::Sig

      sig { override.returns(T::Array[Dependabot::Dependency]) }
      def parse
        entrypoints = entrypoint_repo_paths
        return [] if entrypoints.empty?

        discoveries = Workspace.with_isolated_workspace(
          repo_contents_path: repo_contents_path,
          dependency_files: dependency_files
        ) do |working_directory|
          cli_runner.discover(
            working_directory: working_directory,
            entrypoints: entrypoints,
            kind: dependency_kind,
            exclude_patterns: exclude_patterns
          )
        end

        build_dependencies(discoveries)
      end

      sig { returns(Dependabot::Ecosystem) }
      def ecosystem
        @ecosystem ||= T.let(
          Dependabot::Ecosystem.new(
            name: package_manager_name,
            package_manager: PackageManager.new(detected_version: @detected_cli_version)
          ),
          T.nilable(Dependabot::Ecosystem)
        )
      end

      private

      sig { returns(String) }
      def package_manager_name
        ECOSYSTEM_ARTIFACTS
      end

      sig { returns(String) }
      def dependency_kind
        "artifacts"
      end

      sig { override.void }
      def check_required_files
        return if entrypoint_files.any?

        raise "Could not find any Bicep entrypoints (.bicep or .bicepparam) to parse."
      end

      sig { returns(CliRunner) }
      def cli_runner
        @cli_runner ||= T.let(CliRunner.new, T.nilable(CliRunner))
      end

      sig { returns(T::Array[Dependabot::DependencyFile]) }
      def entrypoint_files
        dependency_files.select do |file|
          !file.support_file? && FileFetcher.bicep_entrypoint?(file.name)
        end
      end

      sig { returns(T::Array[String]) }
      def entrypoint_repo_paths
        entrypoint_files.map { |file| file.path.delete_prefix("/") }.uniq.sort
      end

      sig { returns(String) }
      def directory
        dependency_files.first&.directory || "/"
      end

      class GroupedDependency < T::Struct
        const :name, String
        const :version, String
        const :type, T.nilable(String)
        const :requirements, T::Array[T::Hash[Symbol, T.anything]]
        const :versions, T::Array[T::Hash[String, T.nilable(String)]]
        const :cli_path, String
        const :entrypoints_by_cli, T::Hash[String, T::Array[String]]
      end

      sig { returns(T::Array[String]) }
      def exclude_patterns
        Workspace.normalize_exclude_patterns(options[:exclude_paths], directory)
      end

      sig { params(discoveries: T::Array[CliRunner::EntrypointDiscovery]).returns(T::Array[Dependabot::Dependency]) }
      def build_dependencies(discoveries)
        @detected_cli_version = T.let(
          discoveries.filter_map { |d| d.result.bicep&.running }.first,
          T.nilable(String)
        )

        seen_occurrences = T.let({}, T::Hash[String, T::Boolean])
        grouped = T.let({}, T::Hash[String, GroupedDependency])

        discoveries.each do |discovery|
          collect_discovery(discovery, seen_occurrences, grouped)
        end

        grouped.values.map { |entry| build_dependency(entry) }
      end

      sig do
        params(
          discovery: CliRunner::EntrypointDiscovery,
          seen_occurrences: T::Hash[String, T::Boolean],
          grouped: T::Hash[String, GroupedDependency]
        ).void
      end
      def collect_discovery(discovery, seen_occurrences, grouped)
        discovery.result.dependencies.each do |dep|
          next unless dep.kind == dependency_kind

          dep.occurrences.each do |occ|
            collect_occurrence(dep, occ, discovery, seen_occurrences, grouped)
          end
        end
      end

      sig do
        params(
          dep: CliRunner::DiscoveredDependency,
          occ: CliRunner::DiscoveredOccurrence,
          discovery: CliRunner::EntrypointDiscovery,
          seen_occurrences: T::Hash[String, T::Boolean],
          grouped: T::Hash[String, GroupedDependency]
        ).void
      end
      def collect_occurrence(dep, occ, discovery, seen_occurrences, grouped)
        return unless occ.status == "checked"

        version = occ.version
        return if version.nil? || version.empty?

        occ_key = "#{dep.name}|#{occ.file}|#{occ.line}|#{occ.column}"
        return if seen_occurrences[occ_key]

        seen_occurrences[occ_key] = true
        entry = grouped["#{dep.name}|#{version}"] ||= new_grouped_dependency(dep, version, discovery.result.cli_path)
        cli_key = discovery.result.cli_path
        existing_eps = entry.entrypoints_by_cli[cli_key] || []
        entry.entrypoints_by_cli[cli_key] = (existing_eps + discovery.entrypoints).uniq
        entry.requirements << build_requirement(dep, occ, version)
      end

      sig do
        params(
          dep: CliRunner::DiscoveredDependency,
          version: String,
          cli_path: String
        ).returns(GroupedDependency)
      end
      def new_grouped_dependency(dep, version, cli_path)
        GroupedDependency.new(
          name: dep.name,
          version: version,
          type: dep.type,
          requirements: [],
          versions: dep.versions.map { |v| { "version" => v.version, "published_at" => v.published_at } },
          cli_path: cli_path,
          entrypoints_by_cli: {}
        )
      end

      sig do
        params(
          dep: CliRunner::DiscoveredDependency,
          occ: CliRunner::DiscoveredOccurrence,
          version: String
        ).returns(T::Hash[Symbol, T.anything])
      end
      def build_requirement(dep, occ, version)
        {
          file: Workspace.relative_to_directory(occ.file, directory),
          requirement: version,
          groups: [],
          source: {
            type: dep.type || dependency_kind,
            raw_reference: occ.raw_reference,
            line: occ.line,
            column: occ.column
          }
        }
      end

      sig { params(entry: GroupedDependency).returns(Dependabot::Dependency) }
      def build_dependency(entry)
        discovery_groups = entry.entrypoints_by_cli.map do |cli_path, entrypoints|
          { "cli_path" => cli_path, "entrypoints" => entrypoints }
        end

        Dependency.new(
          name: entry.name,
          version: entry.version,
          requirements: entry.requirements,
          package_manager: package_manager_name,
          metadata: {
            available_versions: entry.versions,
            dependency_type: entry.type,
            cli_path: entry.cli_path,
            entrypoints: entry.entrypoints_by_cli.values.flatten.uniq,
            discovery_groups: discovery_groups,
            exclude_patterns: exclude_patterns,
            directory: directory
          }
        )
      end
    end
  end

  module BicepArtifacts
    class FileParser < Dependabot::Bicep::FileParser
      extend T::Sig

      private

      sig { override.returns(String) }
      def package_manager_name
        Dependabot::Bicep::ECOSYSTEM_ARTIFACTS
      end

      sig { override.returns(String) }
      def dependency_kind
        "artifacts"
      end
    end
  end

  module BicepCli
    class FileParser < Dependabot::Bicep::FileParser
      extend T::Sig

      private

      sig { override.returns(String) }
      def package_manager_name
        Dependabot::Bicep::ECOSYSTEM_CLI
      end

      sig { override.returns(String) }
      def dependency_kind
        "cli"
      end
    end
  end
end

Dependabot::FileParsers.register("bicep_artifacts", Dependabot::BicepArtifacts::FileParser)
Dependabot::FileParsers.register("bicep_cli", Dependabot::BicepCli::FileParser)
