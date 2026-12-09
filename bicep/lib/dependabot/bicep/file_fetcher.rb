# typed: strong
# frozen_string_literal: true

require "sorbet-runtime"
require "dependabot/file_fetchers"
require "dependabot/file_fetchers/base"

module Dependabot
  module Bicep
    class FileFetcher < Dependabot::FileFetchers::Base
      extend T::Sig

      BICEP_FILE_EXTENSIONS = %w(.bicep .bicepparam).freeze
      BICEPCONFIG_FILENAME = "bicepconfig.json"

      sig { override.params(filenames: T::Array[String]).returns(T::Boolean) }
      def self.required_files_in?(filenames)
        filenames.any? { |filename| bicep_entrypoint?(filename) }
      end

      sig { override.returns(String) }
      def self.required_files_message
        "Repo must contain a .bicep or .bicepparam file."
      end

      sig { params(filename: String).returns(T::Boolean) }
      def self.bicep_entrypoint?(filename)
        BICEP_FILE_EXTENSIONS.include?(File.extname(filename).downcase)
      end

      sig { override.returns(T::Array[Dependabot::DependencyFile]) }
      def fetch_files
        unless allow_beta_ecosystems?
          raise Dependabot::DependencyFileNotFound.new(
            nil,
            "Bicep ecosystem is in beta; enable `enable_beta_ecosystems` to use it."
          )
        end

        fetched_files = entrypoint_files
        raise Dependabot::DependencyFileNotFound.new(nil, self.class.required_files_message) if fetched_files.empty?

        config_file = fetch_file_if_present(BICEPCONFIG_FILENAME)
        fetched_files << config_file if config_file
        fetched_files
      end

      private

      sig { returns(T::Array[Dependabot::DependencyFile]) }
      def entrypoint_files
        repo_contents(raise_errors: false)
          .select { |file| file.type == "file" && self.class.bicep_entrypoint?(file.name) }
          .sort_by(&:name)
          .map { |file| fetch_file_from_host(file.name) }
      end
    end
  end
end

Dependabot::FileFetchers.register("bicep_artifacts", Dependabot::Bicep::FileFetcher)
Dependabot::FileFetchers.register("bicep_cli", Dependabot::Bicep::FileFetcher)
