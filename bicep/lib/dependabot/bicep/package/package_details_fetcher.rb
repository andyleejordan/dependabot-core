# typed: strict
# frozen_string_literal: true

require "json"
require "sorbet-runtime"

require "dependabot/bicep"
require "dependabot/bicep/version"
require "dependabot/errors"
require "dependabot/package/package_details"
require "dependabot/package/package_release"
require "dependabot/registry_client"

module Dependabot
  module Bicep
    module Package
      class PackageDetailsFetcher
        extend T::Sig

        sig { params(dependency: Dependabot::Dependency).void }
        def initialize(dependency:)
          @dependency = dependency
        end

        sig { returns(Dependabot::Package::PackageDetails) }
        def fetch
          response = Dependabot::RegistryClient.get(url: tags_url)
          unless response.status == 200
            raise Dependabot::DependencyFileNotResolvable,
                  "MCR returned HTTP #{response.status} for #{dependency.name}"
          end

          tags = JSON.parse(response.body).fetch("tags")
          unless tags.is_a?(Array) && tags.all?(String)
            raise Dependabot::DependencyFileNotResolvable,
                  "MCR returned an invalid tag list for #{dependency.name}"
          end

          releases = tags.filter_map do |tag|
            next unless Version.correct?(tag)

            Dependabot::Package::PackageRelease.new(
              version: Version.new(tag),
              released_at: nil,
              tag: tag
            )
          end

          Dependabot::Package::PackageDetails.new(
            dependency: dependency,
            releases: releases,
            dist_tags: nil
          )
        rescue JSON::ParserError, KeyError => e
          raise Dependabot::DependencyFileNotResolvable,
                "MCR returned invalid JSON for #{dependency.name}: #{e.message}"
        end

        private

        sig { returns(Dependabot::Dependency) }
        attr_reader :dependency

        sig { returns(String) }
        def tags_url
          prefix = "#{PUBLIC_REGISTRY}/"
          unless dependency.name.start_with?(prefix)
            raise Dependabot::DependencyFileNotResolvable,
                  "Refusing to query a non-public Bicep registry for #{dependency.name}"
          end

          repository = dependency.name.delete_prefix(prefix)
          unless repository.start_with?(PUBLIC_MODULE_PREFIX)
            raise Dependabot::DependencyFileNotResolvable,
                  "Refusing to query a non-AVM Bicep module for #{dependency.name}"
          end

          "https://#{PUBLIC_REGISTRY}/v2/#{repository}/tags/list"
        end
      end
    end
  end
end
