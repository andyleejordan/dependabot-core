# typed: strong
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

        result = cli_runner.run_update(
          working_directory: work_dir,
          entrypoints: entrypoints_for(dependency),
          kind: kind_for(dependency),
          target: target_for(dependency, target_version),
          from_version: from_version,
          exclude_patterns: exclude_patterns_for(dependency)
        )

        result.changed_files.each { |rel_path| modified_repo_paths.add(rel_path) }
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

      sig { params(dependency: Dependabot::Dependency).returns(T::Array[String]) }
      def entrypoints_for(dependency)
        from_metadata = dependency.metadata[:entrypoints]
        if from_metadata.is_a?(Array)
          filtered = from_metadata.grep(String).reject(&:empty?)
          return filtered if filtered.any?
        end

        entrypoint_files.map { |file| file.path.delete_prefix("/") }.uniq.sort
      end

      sig { params(dependency: Dependabot::Dependency).returns(T::Array[String]) }
      def exclude_patterns_for(dependency)
        return Workspace.normalize_exclude_patterns(options[:exclude_paths], directory) if
          options.key?(:exclude_paths)

        from_metadata = dependency.metadata[:exclude_patterns]
        from_metadata.is_a?(Array) ? from_metadata.grep(String) : []
      end

      sig { params(dependency: Dependabot::Dependency).returns(String) }
      def kind_for(dependency)
        dependency.package_manager == ECOSYSTEM_CLI ? "cli" : "artifacts"
      end

      sig { params(dependency: Dependabot::Dependency, target_version: String).returns(String) }
      def target_for(dependency, target_version)
        from_metadata = target_from_metadata(dependency, target_version)
        return from_metadata if from_metadata

        return target_version if dependency.package_manager == ECOSYSTEM_CLI

        "br:#{dependency.name.delete_prefix('br:')}:#{target_version}"
      end

      sig { params(dependency: Dependabot::Dependency, target_version: String).returns(T.nilable(String)) }
      def target_from_metadata(dependency, target_version)
        available = dependency.metadata[:available_versions]
        return nil unless available.is_a?(Array)

        match = available.grep(Hash).find do |entry|
          case (version = entry["version"])
          when String then version == target_version
          else false
          end
        end
        return nil unless match

        case (target = match["target"])
        when String then target unless target.empty?
        end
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
