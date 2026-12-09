# typed: strict
# frozen_string_literal: true

require "sorbet-runtime"
require "dependabot/dependency_file"
require "dependabot/errors"
require "dependabot/file_updaters"
require "dependabot/file_updaters/base"
require "dependabot/bicep/cli_runner"
require "dependabot/bicep/file_fetcher"
require "dependabot/bicep/package_manager"
require "dependabot/bicep/workspace"

module Dependabot
  module Bicep
    class FileUpdater < Dependabot::FileUpdaters::Base
      extend T::Sig

      class UpdateInvocation < T::Struct
        const :entrypoints, T::Array[String]
        const :cli_path, T.nilable(String)
      end

      sig { override.returns(T::Array[Dependabot::DependencyFile]) }
      def updated_dependency_files
        updated_files = Workspace.with_isolated_workspace(
          repo_contents_path: repo_contents_path,
          dependency_files: dependency_files
        ) do |work_dir|
          modified_repo_paths = T.let(Set.new, T::Set[String])

          dependencies.each do |dependency|
            update_dependency(work_dir, dependency, modified_repo_paths)
          end

          build_updated_files(work_dir, modified_repo_paths)
        end

        raise Dependabot::DependabotError, "No files were updated!" if updated_files.empty?

        updated_files
      end

      private

      sig do
        params(
          work_dir: String,
          dependency: Dependabot::Dependency,
          modified_repo_paths: T::Set[String]
        ).void
      end
      def update_dependency(work_dir, dependency, modified_repo_paths)
        target_version = dependency.version
        from_version = dependency.previous_version
        return if target_version.nil? || target_version == from_version

        target_arg = target_dependency_arg(dependency, target_version)
        excludes = exclude_patterns_for(dependency)

        update_invocations_for(dependency).each do |invocation|
          result = cli_runner.run_update(
            working_directory: work_dir,
            entrypoints: invocation.entrypoints,
            target_dependency: target_arg,
            from_version: from_version,
            exclude_patterns: excludes,
            cli_path: invocation.cli_path
          )

          result.updated_files.each { |rel_path| modified_repo_paths.add(rel_path) }
        end
      end

      sig { override.void }
      def check_required_files
        return if entrypoint_files.any?

        raise "Could not find any Bicep entrypoints (.bicep or .bicepparam) to update."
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

      sig { returns(String) }
      def directory
        dependency_files.first&.directory || "/"
      end

      sig { params(dependency: Dependabot::Dependency).returns(T::Array[UpdateInvocation]) }
      def update_invocations_for(dependency)
        from_groups = parse_discovery_groups(dependency.metadata[:discovery_groups])
        return from_groups if from_groups.any?

        [
          UpdateInvocation.new(
            entrypoints: entrypoints_for(dependency),
            cli_path: cli_path_for(dependency)
          )
        ]
      end

      sig { params(raw_groups: T.anything).returns(T::Array[UpdateInvocation]) }
      def parse_discovery_groups(raw_groups)
        case raw_groups
        when Array
          raw_groups.filter_map { |group| build_invocation(group) }
        else
          []
        end
      end

      sig { params(group: T.anything).returns(T.nilable(UpdateInvocation)) }
      def build_invocation(group)
        case group
        when Hash
          raw_eps = group["entrypoints"] || group[:entrypoints]
          eps = raw_eps.is_a?(Array) ? raw_eps.grep(String).reject(&:empty?) : []
          return nil if eps.empty?

          raw_cli = group["cli_path"] || group[:cli_path]
          cli = raw_cli.is_a?(String) && !raw_cli.empty? ? raw_cli : nil
          UpdateInvocation.new(entrypoints: eps, cli_path: cli)
        end
      end

      sig { params(dependency: Dependabot::Dependency).returns(T::Array[String]) }
      def entrypoints_for(dependency)
        from_metadata = dependency.metadata[:entrypoints]
        return from_metadata.grep(String).reject(&:empty?) if from_metadata.is_a?(Array) && from_metadata.any?

        entrypoint_files.map { |file| file.path.delete_prefix("/") }.uniq.sort
      end

      sig { params(dependency: Dependabot::Dependency).returns(T::Array[String]) }
      def exclude_patterns_for(dependency)
        return Workspace.normalize_exclude_patterns(options[:exclude_paths], directory) if
          options.key?(:exclude_paths)

        from_metadata = dependency.metadata[:exclude_patterns]
        from_metadata.is_a?(Array) ? from_metadata.grep(String) : []
      end

      sig { params(dependency: Dependabot::Dependency).returns(T.nilable(String)) }
      def cli_path_for(dependency)
        path = dependency.metadata[:cli_path]
        path.is_a?(String) && !path.empty? ? path : nil
      end

      sig { params(dependency: Dependabot::Dependency, target_version: String).returns(String) }
      def target_dependency_arg(dependency, target_version)
        return "bicep@#{target_version}" if dependency.package_manager == ECOSYSTEM_CLI

        "#{dependency.name}:#{target_version}"
      end

      sig { params(work_dir: String, modified_repo_paths: T::Set[String]).returns(T::Array[Dependabot::DependencyFile]) }
      def build_updated_files(work_dir, modified_repo_paths)
        existing_by_path = dependency_files.to_h { |file| [file.path, file] }

        modified_repo_paths.sort.filter_map do |repo_rel_path|
          full_path = Workspace.contained_file_path(work_dir, repo_rel_path)
          next unless full_path

          new_content = File.read(full_path)
          normalized_path = "/#{repo_rel_path.delete_prefix('/')}"
          existing = existing_by_path[normalized_path]

          if existing
            next if existing.content == new_content

            updated_file(file: existing, content: new_content)
          else
            original_content = original_repo_file_content(repo_rel_path)
            next if original_content == new_content

            Dependabot::DependencyFile.new(
              name: Workspace.relative_to_directory(repo_rel_path, directory),
              content: new_content,
              directory: directory
            )
          end
        end
      end

      sig { params(repo_rel_path: String).returns(T.nilable(String)) }
      def original_repo_file_content(repo_rel_path)
        return nil unless repo_contents_path

        original_path = Workspace.contained_file_path(T.must(repo_contents_path), repo_rel_path)
        original_path ? File.read(original_path) : nil
      end
    end
  end
end

Dependabot::FileUpdaters.register("bicep_artifacts", Dependabot::Bicep::FileUpdater)
Dependabot::FileUpdaters.register("bicep_cli", Dependabot::Bicep::FileUpdater)
