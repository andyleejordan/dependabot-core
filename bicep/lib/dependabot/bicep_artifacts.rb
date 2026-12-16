# typed: strong
# frozen_string_literal: true

require "dependabot/bicep/version"
require "dependabot/bicep/requirement"
require "dependabot/bicep/file_fetcher"
require "dependabot/bicep/file_parser"
require "dependabot/bicep/update_checker"
require "dependabot/bicep/file_updater"
require "dependabot/bicep/metadata_finder"

require "dependabot/pull_request_creator/labeler"
Dependabot::PullRequestCreator::Labeler
  .register_label_details("bicep_artifacts", name: "bicep", colour: "0078d4")

require "dependabot/dependency"
Dependabot::Dependency.register_production_check("bicep_artifacts", ->(_) { true })
