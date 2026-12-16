# typed: strong
# frozen_string_literal: true

require "dependabot/version"
require "dependabot/utils"

module Dependabot
  module Bicep
    class Version < Dependabot::Version
      BUILD_METADATA_PATTERN = /\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*\z/

      sig { override.params(version: VersionParameter).void }
      def initialize(version)
        @version_string = T.let(version.to_s.strip, String)
        @semver_without_build = T.let(@version_string.sub(BUILD_METADATA_PATTERN, ""), String)

        super(@semver_without_build)
      end

      sig { override.params(version: VersionParameter).returns(Dependabot::Bicep::Version) }
      def self.new(version)
        T.cast(super, Dependabot::Bicep::Version)
      end

      sig { override.params(version: VersionParameter).returns(T::Boolean) }
      def self.correct?(version)
        return false if version.nil?

        version_str = version.to_s.strip
        return false if version_str.empty?

        stripped = version_str.sub(BUILD_METADATA_PATTERN, "")
        return false if stripped.include?("+")

        super(stripped)
      end

      sig { override.returns(String) }
      def to_s
        @version_string
      end

      sig { override.returns(String) }
      def to_semver
        @semver_without_build
      end

      sig { override.returns(T::Boolean) }
      def prerelease?
        @semver_without_build.include?("-") || super
      end

      sig { override.params(other: T.anything).returns(T.nilable(Integer)) }
      def <=>(other)
        other_version = coerce_for_comparison(other)
        return nil unless other_version

        release_cmp = compare_release_segments(release_segments, other_version.release_segments)
        return release_cmp unless release_cmp.zero?

        compare_prerelease_identifiers(prerelease_identifiers, other_version.prerelease_identifiers)
      end

      protected

      sig { returns(T::Array[Integer]) }
      def release_segments
        core = T.must(@semver_without_build.split("-", 2).first)
        core.split(".").map(&:to_i)
      end

      sig { returns(T::Array[String]) }
      def prerelease_identifiers
        _, pre = @semver_without_build.split("-", 2)
        return [] if pre.nil? || pre.empty?

        pre.split(".")
      end

      private

      sig { params(other: T.anything).returns(T.nilable(Dependabot::Bicep::Version)) }
      def coerce_for_comparison(other)
        case other
        when Dependabot::Bicep::Version
          other
        when Gem::Version
          self.class.new(other)
        when String
          self.class.correct?(other) ? self.class.new(other) : nil
        end
      end

      sig { params(lhs: T::Array[Integer], rhs: T::Array[Integer]).returns(Integer) }
      def compare_release_segments(lhs, rhs)
        [lhs.length, rhs.length].max.times do |idx|
          cmp = (lhs[idx] || 0) <=> (rhs[idx] || 0)
          return cmp unless cmp.zero?
        end

        0
      end

      sig { params(lhs: T::Array[String], rhs: T::Array[String]).returns(Integer) }
      def compare_prerelease_identifiers(lhs, rhs)
        return 0 if lhs.empty? && rhs.empty?
        return 1 if lhs.empty?
        return -1 if rhs.empty?

        [lhs.length, rhs.length].max.times do |idx|
          a = lhs[idx]
          b = rhs[idx]
          return -1 if a.nil?
          return 1 if b.nil?

          cmp = compare_identifier(a, b)
          return cmp unless cmp.zero?
        end

        0
      end

      sig { params(lhs: String, rhs: String).returns(Integer) }
      def compare_identifier(lhs, rhs)
        lhs_num = /\A\d+\z/.match?(lhs)
        rhs_num = /\A\d+\z/.match?(rhs)

        return lhs.to_i <=> rhs.to_i if lhs_num && rhs_num
        return -1 if lhs_num
        return 1 if rhs_num

        T.must(lhs <=> rhs)
      end
    end
  end
end

Dependabot::Utils.register_version_class("bicep_artifacts", Dependabot::Bicep::Version)
Dependabot::Utils.register_version_class("bicep_cli", Dependabot::Bicep::Version)
