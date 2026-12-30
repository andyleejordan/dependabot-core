# typed: strong
# frozen_string_literal: true

require "sorbet-runtime"
require "dependabot/metadata_finders"
require "dependabot/metadata_finders/base"
require "dependabot/source"
require "dependabot/bicep/package_manager"

module Dependabot
  module Bicep
    class MetadataFinder < Dependabot::MetadataFinders::Base
      extend T::Sig

      BICEP_GITHUB_URL = "https://github.com/Azure/bicep"
      BICEP_REGISTRY_MODULES_GITHUB_URL = "https://github.com/Azure/bicep-registry-modules"

      private

      sig { override.returns(T.nilable(Dependabot::Source)) }
      def look_up_source
        return Dependabot::Source.from_url(BICEP_GITHUB_URL) if dependency.package_manager == ECOSYSTEM_COMPILER

        artifact_name = dependency.name.delete_prefix("br:")
        return Dependabot::Source.from_url(BICEP_REGISTRY_MODULES_GITHUB_URL) if
          artifact_name.start_with?("mcr.microsoft.com/bicep/")

        nil
      end
    end
  end
end

Dependabot::MetadataFinders.register("bicep_artifacts", Dependabot::Bicep::MetadataFinder)
Dependabot::MetadataFinders.register("bicep_compiler", Dependabot::Bicep::MetadataFinder)
