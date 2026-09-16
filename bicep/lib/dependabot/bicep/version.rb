# typed: strict
# frozen_string_literal: true

require "dependabot/version"
require "dependabot/utils"

module Dependabot
  module Bicep
    class Version < Dependabot::Version
      extend T::Sig

      sig { override.params(version: VersionParameter).returns(T::Boolean) }
      def self.correct?(version)
        version.is_a?(String) && valid_semver?(version)
      end

      sig { override.returns(String) }
      def to_s
        @original_version
      end
    end
  end
end

Dependabot::Utils.register_version_class("bicep", Dependabot::Bicep::Version)
