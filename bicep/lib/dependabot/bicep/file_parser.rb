# typed: strong
# frozen_string_literal: true

require "sorbet-runtime"
require "dependabot/dependency"
require "dependabot/ecosystem"
require "dependabot/file_parsers"
require "dependabot/file_parsers/base"
require "dependabot/bicep/cli_runner"
require "dependabot/bicep/file_fetcher"
require "dependabot/bicep/package_manager"
require "dependabot/bicep/workspace"

module Dependabot
  module Bicep
    class FileParser < Dependabot::FileParsers::Base
      extend T::Sig

      class GroupedDependency < T::Struct
        const :name, String
        prop :version, Version
        const :type, T.nilable(String)
        const :requirements, T::Array[T::Hash[Symbol, T.anything]]
        const :versions, T::Array[T::Hash[String, T.nilable(String)]]
      end

      sig { override.returns(T::Array[Dependabot::Dependency]) }
      def parse
        entrypoints = Workspace.entrypoint_paths(dependency_files)
        return [] if entrypoints.empty?

        result = Workspace.with_workspace(
          repo_contents_path: repo_contents_path,
          dependency_files: dependency_files,
          read_only: true
        ) do |working_directory|
          cli_runner.run_outdated(
            working_directory: working_directory,
            entrypoints: entrypoints,
            kind: dependency_kind,
            exclude_patterns: exclude_patterns
          )
        end

        build_dependencies(result, entrypoints)
      end

      sig { returns(Dependabot::Ecosystem) }
      def ecosystem
        @ecosystem ||= T.let(
          Dependabot::Ecosystem.new(
            name: package_manager_name,
            package_manager: PackageManager.new
          ),
          T.nilable(Dependabot::Ecosystem)
        )
      end

      private

      sig { returns(String) }
      def package_manager_name
        ECOSYSTEM_ARTIFACT
      end

      sig { returns(String) }
      def dependency_kind
        "artifact"
      end

      sig { override.void }
      def check_required_files
        return if Workspace.entrypoint_paths(dependency_files).any?

        raise "Could not find any Bicep entrypoints (.bicep or .bicepparam) to parse."
      end

      sig { returns(CliRunner) }
      def cli_runner
        @cli_runner ||= T.let(CliRunner.new, T.nilable(CliRunner))
      end

      sig { returns(String) }
      def directory
        dependency_files.first&.directory || "/"
      end

      sig { returns(T::Array[String]) }
      def exclude_patterns
        @exclude_patterns ||= T.let(
          Workspace.normalize_exclude_patterns(options[:exclude_paths], dependency_files.map(&:directory).uniq),
          T.nilable(T::Array[String])
        )
      end

      sig do
        params(
          result: CliRunner::OutdatedResult,
          entrypoints: T::Array[String]
        ).returns(T::Array[Dependabot::Dependency])
      end
      def build_dependencies(result, entrypoints)
        seen_occurrences = T.let(Set.new, T::Set[[String, String, Integer, Integer]])
        grouped = T.let({}, T::Hash[String, GroupedDependency])

        result.dependencies.each do |dep|
          raise Dependabot::DependabotError, "Unexpected Bicep kind: #{dep.kind}" unless dep.kind == dependency_kind

          dep.occurrences.each do |occ|
            collect_occurrence(dep, occ, seen_occurrences, grouped)
          end
        end

        grouped.values.map { |entry| build_dependency(entry, entrypoints) }
      end

      sig do
        params(
          dep: CliRunner::DiscoveredDependency,
          occ: CliRunner::DiscoveredOccurrence,
          seen_occurrences: T::Set[[String, String, Integer, Integer]],
          grouped: T::Hash[String, GroupedDependency]
        ).void
      end
      def collect_occurrence(dep, occ, seen_occurrences, grouped)
        Workspace.validate_repo_path!(occ.file)
        if occ.status == "unsupported"
          Dependabot.logger.info("Skipping #{dep.name} at #{occ.file}:#{occ.line} (#{occ.reason})")
          return
        end
        unless occ.status == "checked"
          raise Dependabot::DependabotError, "Invalid Bicep occurrence status: #{occ.status}"
        end

        version = occ.version
        return if version.nil? || version.empty?

        occ_key = [dep.name, occ.file, occ.line, occ.column]
        return unless seen_occurrences.add?(occ_key)

        # Dependabot tracks updates by name. The oldest pin can need an update even when the newest is current.
        current = Version.new(version)
        entry = grouped[dep.name] ||= new_grouped_dependency(dep, current)
        entry.version = current if current < entry.version
        entry.requirements << build_requirement(dep, occ, version)
      end

      sig { params(dep: CliRunner::DiscoveredDependency, version: Version).returns(GroupedDependency) }
      def new_grouped_dependency(dep, version)
        GroupedDependency.new(
          name: dep.name,
          version: version,
          type: dep.type,
          requirements: [],
          versions: dep.versions.map do |v|
            { "version" => v.version, "target" => v.target, "published_at" => v.published_at }
          end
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
            reference: occ.reference,
            line: occ.line,
            column: occ.column
          }
        }
      end

      sig { params(entry: GroupedDependency, entrypoints: T::Array[String]).returns(Dependabot::Dependency) }
      def build_dependency(entry, entrypoints)
        Dependency.new(
          name: entry.name,
          version: entry.version.to_s,
          requirements: entry.requirements,
          package_manager: package_manager_name,
          metadata: {
            available_versions: entry.versions,
            dependency_type: entry.type,
            entrypoints: entrypoints,
            exclude_patterns: exclude_patterns,
            directory: directory
          }
        )
      end
    end
  end

  module BicepCompiler
    class FileParser < Dependabot::Bicep::FileParser
      extend T::Sig

      private

      sig { override.returns(String) }
      def package_manager_name
        Dependabot::Bicep::ECOSYSTEM_COMPILER
      end

      sig { override.returns(String) }
      def dependency_kind
        "compiler"
      end
    end
  end
end

Dependabot::FileParsers.register("bicep_artifact", Dependabot::Bicep::FileParser)
Dependabot::FileParsers.register("bicep_compiler", Dependabot::BicepCompiler::FileParser)
