# typed: strong
# frozen_string_literal: true

require "sorbet-runtime"
require "dependabot/ecosystem"
require "dependabot/bicep/version"

module Dependabot
  module Bicep
    ECOSYSTEM_ARTIFACTS = "bicep_artifacts"
    ECOSYSTEM_CLI = "bicep_cli"
    PACKAGE_MANAGER = "bicep"

    # First Bicep CLI version implementing `bicep dependency` (schemaVersion 1).
    MINIMUM_SUPPORTED_CLI_VERSION = "0.50.0"

    class PackageManager < Dependabot::Ecosystem::VersionManager
      extend T::Sig

      SUPPORTED_VERSIONS = T.let(
        [Version.new(MINIMUM_SUPPORTED_CLI_VERSION)].freeze,
        T::Array[Dependabot::Version]
      )
      DEPRECATED_VERSIONS = T.let([].freeze, T::Array[Dependabot::Version])

      sig { params(detected_version: T.nilable(String)).void }
      def initialize(detected_version: nil)
        super(
          name: PACKAGE_MANAGER,
          version: detected_version ? Version.new(detected_version) : nil,
          deprecated_versions: DEPRECATED_VERSIONS,
          supported_versions: SUPPORTED_VERSIONS
        )
      end

      sig { override.returns(T::Boolean) }
      def deprecated?
        false
      end

      sig { override.returns(T::Boolean) }
      def unsupported?
        false
      end
    end
  end
end
