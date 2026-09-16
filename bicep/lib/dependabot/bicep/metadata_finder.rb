# typed: strict
# frozen_string_literal: true

require "dependabot/metadata_finders"
require "dependabot/metadata_finders/base"
require "dependabot/bicep"

module Dependabot
  module Bicep
    class MetadataFinder < Dependabot::MetadataFinders::Base
      extend T::Sig

      private

      sig { override.returns(T.nilable(Dependabot::Source)) }
      def look_up_source
        Dependabot::Source.new(
          provider: "github",
          repo: SOURCE_REPOSITORY,
          directory: module_directory
        )
      end

      sig { override.returns(T.nilable(String)) }
      def suggested_changelog_url
        "https://github.com/#{SOURCE_REPOSITORY}/blob/main/#{module_directory}/CHANGELOG.md"
      end

      sig { returns(String) }
      def module_directory
        dependency.name.delete_prefix("#{PUBLIC_REGISTRY}/bicep/")
      end
    end
  end
end

Dependabot::MetadataFinders.register("bicep", Dependabot::Bicep::MetadataFinder)
