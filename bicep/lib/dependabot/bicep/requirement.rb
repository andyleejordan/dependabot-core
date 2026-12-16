# typed: strong
# frozen_string_literal: true

require "dependabot/requirement"
require "dependabot/utils"
require "dependabot/bicep/version"

module Dependabot
  module Bicep
    class Requirement < Dependabot::Requirement
      sig { override.params(requirement_string: T.nilable(String)).returns(T::Array[Dependabot::Requirement]) }
      def self.requirements_array(requirement_string)
        [new(requirement_string)]
      end

      sig { params(requirements: T.nilable(String)).void }
      def initialize(*requirements)
        requirements = requirements.flatten.flat_map do |req_string|
          req_string&.split(",")&.map(&:strip)
        end.compact

        super(requirements)
      end
    end
  end
end

Dependabot::Utils.register_requirement_class("bicep_artifacts", Dependabot::Bicep::Requirement)
Dependabot::Utils.register_requirement_class("bicep_cli", Dependabot::Bicep::Requirement)
