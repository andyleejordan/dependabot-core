# typed: strict
# frozen_string_literal: true

require "dependabot/requirement"
require "dependabot/utils"

module Dependabot
  module Bicep
    class Requirement < Dependabot::Requirement
      extend T::Sig

      sig do
        override
          .params(requirement_string: T.nilable(String))
          .returns(T::Array[Dependabot::Requirement])
      end
      def self.requirements_array(requirement_string)
        [new(requirement_string)]
      end
    end
  end
end

Dependabot::Utils.register_requirement_class("bicep", Dependabot::Bicep::Requirement)
