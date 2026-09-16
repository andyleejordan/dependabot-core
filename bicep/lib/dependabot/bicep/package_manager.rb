# typed: strong
# frozen_string_literal: true

require "sorbet-runtime"

require "dependabot/ecosystem"
require "dependabot/bicep/version"

module Dependabot
  module Bicep
    class BicepPackageManager < Dependabot::Ecosystem::VersionManager
      extend T::Sig

      VERSION = "0.47.16"

      sig { void }
      def initialize
        super(
          name: PACKAGE_MANAGER,
          version: Version.new(VERSION)
        )
      end
    end
  end
end
