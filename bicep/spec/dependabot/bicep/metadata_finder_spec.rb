# typed: false
# frozen_string_literal: true

require "spec_helper"
require "dependabot/bicep/metadata_finder"
require_common_spec "metadata_finders/shared_examples_for_metadata_finders"

RSpec.describe Dependabot::Bicep::MetadataFinder do
  subject(:finder) { described_class.new(dependency: dependency, credentials: []) }

  let(:dependency) do
    Dependabot::Dependency.new(
      name: "mcr.microsoft.com/bicep/avm/res/storage/storage-account",
      version: "0.18.0",
      package_manager: "bicep",
      requirements: []
    )
  end

  it_behaves_like "a dependency metadata finder"

  it "links to the AVM source repository" do
    expect(finder.source_url).to eq("https://github.com/Azure/bicep-registry-modules")
  end
end
