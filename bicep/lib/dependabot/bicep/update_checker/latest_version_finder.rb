# typed: strict
# frozen_string_literal: true

require "sorbet-runtime"

require "dependabot/bicep/package/package_details_fetcher"
require "dependabot/package/package_latest_version_finder"

module Dependabot
  module Bicep
    class UpdateChecker < Dependabot::UpdateCheckers::Base
      class LatestVersionFinder < Dependabot::Package::PackageLatestVersionFinder
        extend T::Sig

        sig { override.returns(T.nilable(Dependabot::Package::PackageDetails)) }
        def package_details
          @package_details ||= Dependabot::Bicep::Package::PackageDetailsFetcher
                               .new(dependency: dependency)
                               .fetch
        end

        private

        sig { override.returns(T::Boolean) }
        def cooldown_enabled? = false
      end
    end
  end
end
