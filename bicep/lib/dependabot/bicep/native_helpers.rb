# typed: strict
# frozen_string_literal: true

require "pathname"
require "sorbet-runtime"

module Dependabot
  module Bicep
    module NativeHelpers
      extend T::Sig

      sig { returns(String) }
      def self.helper_path
        File.join(native_helpers_root, "bicep-parser")
      end

      sig { returns(String) }
      def self.native_helpers_root
        helpers_root = ENV.fetch("DEPENDABOT_NATIVE_HELPERS_PATH", nil)
        return File.join(helpers_root, "bicep", "bin") if helpers_root

        Pathname.new(File.join(__dir__, "../../../helpers/install-dir")).cleanpath.to_path
      end
    end
  end
end
