# typed: strong
# frozen_string_literal: true

module Dependabot
  module Bicep
    ECOSYSTEM = "bicep"
    PACKAGE_MANAGER = "bicep"
    PUBLIC_REGISTRY = "mcr.microsoft.com"
    PUBLIC_MODULE_PREFIX = "bicep/avm/"
    SOURCE_REPOSITORY = "Azure/bicep-registry-modules"
  end
end

# These all need to be required so the various classes can be registered in a
# lookup table of package manager names to concrete classes.
require "dependabot/bicep/file_fetcher"
require "dependabot/bicep/file_parser"
require "dependabot/bicep/update_checker"
require "dependabot/bicep/file_updater"
require "dependabot/bicep/metadata_finder"
require "dependabot/bicep/package_manager"
require "dependabot/bicep/version"
require "dependabot/bicep/requirement"

require "dependabot/pull_request_creator/labeler"
Dependabot::PullRequestCreator::Labeler
  .register_label_details("bicep", name: "bicep", colour: "000000")

require "dependabot/dependency"
Dependabot::Dependency.register_production_check("bicep", ->(_) { true })
