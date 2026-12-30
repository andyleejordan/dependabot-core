# typed: strong
# frozen_string_literal: true

require "fileutils"
require "find"
require "pathname"
require "sorbet-runtime"
require "dependabot/dependency_file"
require "dependabot/file_filtering"
require "dependabot/shared_helpers"

module Dependabot
  module Bicep
    module Workspace
      extend T::Sig

      sig do
        type_parameters(:U)
          .params(
            repo_contents_path: T.nilable(String),
            dependency_files: T::Array[Dependabot::DependencyFile],
            block: T.proc.params(dir: String).returns(T.type_parameter(:U))
          )
          .returns(T.type_parameter(:U))
      end
      def self.with_isolated_workspace(repo_contents_path:, dependency_files:, &block)
        SharedHelpers.in_a_temporary_directory do |temp_dir|
          work_dir = File.realpath(temp_dir.to_s)

          copy_repo_without_symlinks(repo_contents_path, work_dir) if
            repo_contents_path && Dir.exist?(repo_contents_path)

          overlay_dependency_files(work_dir, dependency_files)

          yield(work_dir)
        end
      end

      sig { params(work_dir: String, repo_rel_path: String).returns(T.nilable(String)) }
      def self.contained_file_path(work_dir, repo_rel_path)
        validate_repo_path!(repo_rel_path)
        work_root = File.realpath(work_dir)
        candidate = File.expand_path(repo_rel_path.delete_prefix("/"), work_root)
        return nil unless candidate.start_with?("#{work_root}/")
        return nil if File.symlink?(candidate) || !File.file?(candidate)

        resolved = File.realpath(candidate)
        return nil unless resolved.start_with?("#{work_root}/")

        resolved
      end

      sig { params(repo_relative_path: String, directory: String).returns(String) }
      def self.relative_to_directory(repo_relative_path, directory)
        clean_repo_path = Pathname.new("/#{repo_relative_path.delete_prefix('/')}").cleanpath
        base_dir = Pathname.new(directory).cleanpath
        clean_repo_path.relative_path_from(base_dir).to_s
      end

      sig { params(path: String).void }
      def self.validate_repo_path!(path)
        return unless path.start_with?("/") || path.split("/").include?("..")

        raise Dependabot::DependencyFileNotParseable.new(path, "Bicep path outside repository: #{path}")
      end

      sig { params(raw_excludes: T.anything, directories: T::Array[String]).returns(T::Array[String]) }
      def self.normalize_exclude_patterns(raw_excludes, directories)
        patterns = case raw_excludes
                   when Array then raw_excludes.grep(String)
                   else return []
                   end

        patterns.reject(&:empty?).flat_map do |pattern|
          roots = pattern.start_with?("/") ? ["/"] : directories
          # Bicep's * matches one path segment, but a Dependabot filename glob matches at any depth.
          pattern = "**/#{pattern}" if pattern.include?("*") && !pattern.include?("/")
          roots.flat_map do |root|
            path = FileFiltering.normalize_path(File.join(root, pattern))
            next ["#{path}/**"] if pattern.end_with?("/")
            next [path] if path.include?("*")

            [path, "#{path}/**"]
          end
        end.uniq
      end

      sig { params(files: T::Array[Dependabot::DependencyFile]).returns(T::Array[String]) }
      def self.entrypoint_paths(files)
        files.filter_map do |file|
          # Grouped updates overlay reached modules too. Their siblings aren't new entrypoints.
          next if file.support_file? || File.dirname(file.path) != file.directory

          file.path.delete_prefix("/") if FileFetcher.bicep_entrypoint?(file.name)
        end.uniq.sort
      end

      sig { params(source_root: String, work_dir: String).void }
      def self.copy_repo_without_symlinks(source_root, work_dir)
        real_source = File.realpath(source_root)
        Find.find(real_source) do |path|
          next if path == real_source

          rel = path.delete_prefix("#{real_source}/")
          if rel == ".git" || File.symlink?(path)
            Find.prune
            next
          end

          dest = File.join(work_dir, rel)
          if File.directory?(path)
            FileUtils.mkdir_p(dest)
          elsif File.file?(path)
            FileUtils.mkdir_p(File.dirname(dest))
            FileUtils.cp(path, dest)
          end
        end
      end
      private_class_method :copy_repo_without_symlinks

      sig { params(work_dir: String, dependency_files: T::Array[Dependabot::DependencyFile]).void }
      def self.overlay_dependency_files(work_dir, dependency_files)
        dependency_files.each do |file|
          next unless file.content

          rel_path = file.path.delete_prefix("/")
          full_path = File.expand_path(rel_path, work_dir)
          next unless full_path.start_with?("#{work_dir}/")

          FileUtils.mkdir_p(File.dirname(full_path))
          File.write(full_path, T.must(file.content))
        end
      end
      private_class_method :overlay_dependency_files
    end
  end
end
