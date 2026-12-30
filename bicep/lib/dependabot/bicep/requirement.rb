# typed: strict
# frozen_string_literal: true

require "dependabot/requirement"
require "dependabot/utils"
require "dependabot/bicep/version"

module Dependabot
  module Bicep
    class Requirement < Dependabot::Requirement
      quoted = OPS.keys.map { |k| Regexp.quote(k) }.join("|")
      version_pattern = "#{Gem::Version::VERSION_PATTERN}(?:\\+[0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*)?"

      PATTERN_RAW = T.let("\\s*(#{quoted})?\\s*(#{version_pattern})\\s*".freeze, String)
      PATTERN = /\A#{PATTERN_RAW}\z/

      # Parse strict SemVer operands directly into Bicep::Version so prerelease
      # precedence and `+build` metadata follow SemVer 2.0.0 rather than RubyGems.
      sig { override.params(obj: T.any(Gem::Version, String)).returns([String, Gem::Version]) }
      def self.parse(obj)
        if obj.is_a?(String) && (matches = PATTERN.match(obj)) && Bicep::Version.correct?(T.must(matches[2]))
          return [matches[1] || "=", Bicep::Version.new(T.must(matches[2]))]
        end

        super
      end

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
Dependabot::Utils.register_requirement_class("bicep_compiler", Dependabot::Bicep::Requirement)
