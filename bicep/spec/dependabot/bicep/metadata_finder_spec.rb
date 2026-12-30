# typed: strict
# frozen_string_literal: true

require "spec_helper"
require "dependabot/dependency"
require "dependabot/bicep/metadata_finder"

RSpec.describe Dependabot::Bicep::MetadataFinder do
  describe "#source_url" do
    it "returns Azure/bicep for bicep_compiler" do
      dependency = Dependabot::Dependency.new(
        name: "bicep",
        version: "0.50.0",
        requirements: [],
        package_manager: "bicep_compiler"
      )
      finder = described_class.new(dependency: dependency, credentials: [])
      expect(finder.source_url).to eq("https://github.com/Azure/bicep")
    end

    it "returns Azure/bicep-registry-modules for public MCR Bicep artifacts" do
      dependency = Dependabot::Dependency.new(
        name: "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account",
        version: "0.9.1",
        requirements: [],
        package_manager: "bicep_artifacts"
      )
      finder = described_class.new(dependency: dependency, credentials: [])
      expect(finder.source_url).to eq("https://github.com/Azure/bicep-registry-modules")
    end

    it "returns nil for private registries" do
      dependency = Dependabot::Dependency.new(
        name: "mycorp.azurecr.io/modules/network",
        version: "1.0.0",
        requirements: [],
        package_manager: "bicep_artifacts"
      )
      finder = described_class.new(dependency: dependency, credentials: [])
      expect(finder.source_url).to be_nil
    end
  end
end
