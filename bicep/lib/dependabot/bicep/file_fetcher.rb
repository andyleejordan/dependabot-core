# typed: strict
# frozen_string_literal: true

require "dependabot/file_fetchers"
require "dependabot/file_fetchers/base"
require "dependabot/bicep"

module Dependabot
  module Bicep
    class FileFetcher < Dependabot::FileFetchers::Base
      extend T::Sig

      sig { override.returns(String) }
      def self.required_files_message
        "Repo must contain at least one .bicep file."
      end

      sig { override.params(filenames: T::Array[String]).returns(T::Boolean) }
      def self.required_files_in?(filenames)
        filenames.any? { |name| name.end_with?(".bicep") }
      end

      sig { override.returns(T::Array[DependencyFile]) }
      def fetch_files
        unless allow_beta_ecosystems?
          raise Dependabot::DependencyFileNotFound.new(
            nil,
            "Bicep support is currently in beta. Set ALLOW_BETA_ECOSYSTEMS=true to enable it."
          )
        end

        fetched_files = repo_contents.filter_map do |entry|
          next unless entry.type == "file"
          next unless entry.name.end_with?(".bicep") || entry.name == "bicepconfig.json"

          fetch_file_from_host(entry.name)
        end

        return fetched_files if self.class.required_files_in?(fetched_files.map(&:name))

        raise Dependabot::DependencyFileNotFound.new(nil, self.class.required_files_message)
      end

      sig { override.returns(T.nilable(T::Hash[Symbol, T.anything])) }
      def ecosystem_versions
        { package_managers: { PACKAGE_MANAGER => BicepPackageManager::VERSION } }
      end
    end
  end
end

Dependabot::FileFetchers.register("bicep", Dependabot::Bicep::FileFetcher)
