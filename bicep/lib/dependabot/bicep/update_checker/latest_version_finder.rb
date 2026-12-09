# typed: strict
# frozen_string_literal: true

require "time"
require "sorbet-runtime"
require "dependabot/package/package_details"
require "dependabot/package/package_latest_version_finder"
require "dependabot/package/package_release"
require "dependabot/update_checkers/base"
require "dependabot/bicep/package_manager"
require "dependabot/bicep/version"

module Dependabot
  module Bicep
    class UpdateChecker < Dependabot::UpdateCheckers::Base
      class LatestVersionFinder < Dependabot::Package::PackageLatestVersionFinder
        extend T::Sig

        sig { override.returns(T.nilable(Dependabot::Package::PackageDetails)) }
        def package_details
          @package_details ||= T.let(build_package_details, T.nilable(Dependabot::Package::PackageDetails))
        end

        protected

        sig do
          override
            .params(releases: T::Array[Dependabot::Package::PackageRelease])
            .returns(T::Array[Dependabot::Package::PackageRelease])
        end
        def apply_post_fetch_latest_versions_filter(releases)
          filter_cli_prereleases(releases)
        end

        sig do
          override
            .params(releases: T::Array[Dependabot::Package::PackageRelease])
            .returns(T::Array[Dependabot::Package::PackageRelease])
        end
        def apply_post_fetch_lowest_security_fix_versions_filter(releases)
          filter_cli_prereleases(releases)
        end

        sig { override.returns(T::Boolean) }
        def cooldown_enabled?
          true
        end

        private

        sig { returns(Dependabot::Package::PackageDetails) }
        def build_package_details
          raw_versions = dependency.metadata[:available_versions]
          releases = Array(raw_versions).filter_map do |entry|
            next unless entry.is_a?(Hash)

            version_str = entry["version"] || entry[:version]
            next unless version_str.is_a?(String) && Version.correct?(version_str)

            published_at = entry["published_at"] || entry[:published_at]
            Dependabot::Package::PackageRelease.new(
              version: Version.new(version_str),
              released_at: parse_released_at(published_at)
            )
          end

          Dependabot::Package::PackageDetails.new(
            dependency: dependency,
            releases: releases
          )
        end

        sig { params(value: T.anything).returns(T.nilable(Time)) }
        def parse_released_at(value)
          case value
          when Time
            value
          when String
            return nil if value.strip.empty?

            Time.iso8601(value)
          end
        rescue ArgumentError
          nil
        end

        sig do
          params(releases: T::Array[Dependabot::Package::PackageRelease])
            .returns(T::Array[Dependabot::Package::PackageRelease])
        end
        def filter_cli_prereleases(releases)
          return releases unless dependency.package_manager == ECOSYSTEM_CLI

          # `bicep.version` in bicepconfig.json does not support prerelease versions.
          releases.reject { |release| release.version.prerelease? }
        end
      end
    end
  end
end
