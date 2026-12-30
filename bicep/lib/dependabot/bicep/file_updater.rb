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
        return if target_version.nil? || target_version == dependency.previous_version

        from_versions = changed_versions(dependency)
        entrypoints = dependency.metadata_string_array(:entrypoints) || Workspace.entrypoint_paths(dependency_files)
        kind = dependency.package_manager == ECOSYSTEM_COMPILER ? "compiler" : "artifact"
        exclusions = exclude_patterns_for(dependency)
        if modified_repo_paths.any?
          inventory = cli_runner.run_outdated(
            working_directory: work_dir, entrypoints: entrypoints, kind: kind, exclude_patterns: exclusions
          )
          from_versions = remaining_versions(inventory, dependency, modified_repo_paths, from_versions)
        end

        target = target_for(dependency, target_version)
        from_versions.each do |from_version|
          result = cli_runner.run_update(
            working_directory: work_dir,
            entrypoints: entrypoints,
            kind: kind,
            target: target,
            from_version: from_version,
            exclude_patterns: exclusions
          )

          raise Dependabot::DependencyFileNotResolvable, "Bicep reported no changes" if result.changed_files.empty?

          result.changed_files.each { |rel_path| modified_repo_paths.add(rel_path) }
        end
      end

      sig { params(dependency: Dependabot::Dependency).returns(T::Array[String]) }
      def changed_versions(dependency)
        previous = (dependency.previous_requirements || []).filter_map(&:requirement_string).uniq
        previous = Array(dependency.previous_version) if previous.empty?
        raise Dependabot::DependencyFileNotResolvable, "Missing Bicep --from version" if previous.empty?

        previous - dependency.requirements.filter_map(&:requirement_string)
      end

      sig do
        params(
          inventory: CliRunner::OutdatedResult,
          dependency: Dependabot::Dependency,
          modified: T::Set[String],
          from_versions: T::Array[String]
        ).returns(T::Array[String])
      end
      def remaining_versions(inventory, dependency, modified, from_versions)
        occurrences = inventory.dependencies.select { |dep| dep.name == dependency.name }
                               .flat_map(&:occurrences).select { |occ| occ.status == "checked" }
        updated = occurrences.any? { |occ| modified.include?(occ.file) && occ.version == dependency.version }
        return from_versions unless updated

        from_versions & occurrences.filter_map(&:version)
      end

      sig { override.void }
      def check_required_files
        return if Workspace.entrypoint_paths(dependency_files).any?

        raise "Could not find any Bicep entrypoints (.bicep or .bicepparam) to update."
      end

      sig { returns(CliRunner) }
      def cli_runner
        @cli_runner ||= T.let(CliRunner.new, T.nilable(CliRunner))
      end

      sig { returns(String) }
      def directory
        dependency_files.first&.directory || "/"
      end

      sig { params(dependency: Dependabot::Dependency).returns(T::Array[String]) }
      def exclude_patterns_for(dependency)
        return dependency.metadata_string_array(:exclude_patterns) || [] unless options.key?(:exclude_paths)

        Workspace.normalize_exclude_patterns(options[:exclude_paths], dependency_files.map(&:directory).uniq)
      end

      sig { params(dependency: Dependabot::Dependency, target_version: String).returns(String) }
      def target_for(dependency, target_version)
        versions = dependency.metadata_array(:available_versions) || []
        match = versions.grep(Hash).find do |entry|
          case (version = entry["version"])
          when String then version == target_version
          else false
          end
        end
        case (target = match&.fetch("target", nil))
        when String then return target unless target.empty?
        end

        raise Dependabot::DependencyFileNotResolvable, "Missing Bicep target for #{dependency.name} #{target_version}"
      end

      sig { params(work_dir: String, modified_repo_paths: T::Set[String]).returns(T::Array[Dependabot::DependencyFile]) }
      def build_updated_files(work_dir, modified_repo_paths)
        existing_by_path = dependency_files.to_h { |file| [file.path, file] }

        modified_repo_paths.sort.filter_map do |repo_rel_path|
          full_path = Workspace.contained_file_path(work_dir, repo_rel_path)
          raise Dependabot::DependabotError, "Invalid Bicep changed file: #{repo_rel_path}" unless full_path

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
Dependabot::FileUpdaters.register("bicep_compiler", Dependabot::Bicep::FileUpdater)
