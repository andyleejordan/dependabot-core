# typed: false
# frozen_string_literal: true

require "spec_helper"
require "dependabot/bicep/update_checker"
require_common_spec "update_checkers/shared_examples_for_update_checkers"

RSpec.describe Dependabot::Bicep::UpdateChecker do
  subject(:checker) do
    described_class.new(
      dependency: dependency,
      dependency_files: [],
      credentials: []
    )
  end

  let(:dependency) do
    Dependabot::Dependency.new(
      name: "mcr.microsoft.com/bicep/avm/res/storage/storage-account",
      version: "0.9.0",
      package_manager: "bicep",
      requirements: [{
        requirement: "0.9.0",
        file: "main.bicep",
        groups: [],
        source: { type: "bicep_module" }
      }]
    )
  end

  before do
    response = instance_double(
      Excon::Response,
      status: 200,
      body: JSON.dump("tags" => ["0.9.0", "0.10.0", "0.9.10", "latest"])
    )
    allow(Dependabot::RegistryClient).to receive(:get).and_return(response)
  end

  it_behaves_like "an update checker"

  it "orders available tags as SemVer rather than lexicographically" do
    expect(checker.latest_version.to_s).to eq("0.10.0")
  end
end
