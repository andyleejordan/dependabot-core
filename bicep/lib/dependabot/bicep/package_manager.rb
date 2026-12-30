# typed: strong
# frozen_string_literal: true

require "sorbet-runtime"
require "dependabot/ecosystem"
require "dependabot/bicep/version"

module Dependabot
  module Bicep
    ECOSYSTEM_ARTIFACTS = "bicep_artifacts"
    ECOSYSTEM_COMPILER = "bicep_compiler"
    PACKAGE_MANAGER = "bicep"

    class PackageManager < Dependabot::Ecosystem::VersionManager
      extend T::Sig

      sig { params(detected_version: T.nilable(String)).void }
      def initialize(detected_version: nil)
        super(name: PACKAGE_MANAGER, version: detected_version ? Version.new(detected_version) : nil)
      end
    end
  end
end
