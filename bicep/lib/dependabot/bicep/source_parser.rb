# typed: strict
# frozen_string_literal: true

require "sorbet-runtime"

require "dependabot/bicep/native_helpers"
require "dependabot/shared_helpers"

module Dependabot
  module Bicep
    class SourceParser
      extend T::Sig

      sig { params(file: Dependabot::DependencyFile).returns(T::Array[T::Hash[String, Object]]) }
      def self.parse(file)
        result = SharedHelpers.run_helper_subprocess(
          command: NativeHelpers.helper_path,
          function: "parse",
          args: {
            content: T.must(file.content),
            filename: file.name
          }
        )

        T.cast(result, T::Array[T::Hash[String, Object]])
      rescue SharedHelpers::HelperSubprocessFailed => e
        raise Dependabot::DependencyFileNotParseable, e.message
      end
    end
  end
end
