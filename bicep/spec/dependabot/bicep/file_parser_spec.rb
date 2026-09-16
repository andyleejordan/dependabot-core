# typed: false
# frozen_string_literal: true

require "spec_helper"
require "dependabot/dependency_file"
require "dependabot/bicep"
require_common_spec "file_parsers/shared_examples_for_file_parsers"

RSpec.describe Dependabot::Bicep::FileParser do
  subject(:parser) do
    described_class.new(
      dependency_files: dependency_files,
      source: source
    )
  end

  let(:source) do
    Dependabot::Source.new(
      provider: "github",
      repo: "example/bicep-project",
      directory: "/"
    )
  end

  let(:dependency_files) { [module_file] }

  let(:module_file) do
    Dependabot::DependencyFile.new(
      name: "main.bicep",
      content: module_file_content
    )
  end

  let(:module_file_content) do
    "module storage 'br/public:avm/res/storage/storage-account:0.18.0' = { name: 'storage' }\n"
  end

  it_behaves_like "a dependency file parser"

  it "parses the built-in public AVM alias" do
    dependency = parser.parse.fetch(0)

    expect(dependency.name).to eq("mcr.microsoft.com/bicep/avm/res/storage/storage-account")
    expect(dependency.version).to eq("0.18.0")
    expect(dependency.requirements.fetch(0).file).to eq("main.bicep")
  end

  it "parses the equivalent explicit MCR reference" do
    module_file.content =
      "module storage 'br:mcr.microsoft.com/bicep/avm/res/storage/storage-account:0.18.0' = { name: 'x' }\n"

    expect(parser.parse.fetch(0).name).to eq("mcr.microsoft.com/bicep/avm/res/storage/storage-account")
  end

  it "ignores comments, strings, resource API versions, and non-AVM modules" do
    module_file.content = <<~BICEP
      // module fake 'br/public:avm/res/fake/fake:9.9.9' = {}
      var misleading = 'br/public:avm/res/fake/fake:9.9.9'
      resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' = {}
      module other 'br:mcr.microsoft.com/bicep/contoso/example:1.0.0' = { name: 'other' }
    BICEP

    expect(parser.parse).to be_empty
  end

  it "does not treat an overridden private public alias as MCR" do
    config = Dependabot::DependencyFile.new(
      name: "bicepconfig.json",
      content: JSON.dump(
        "moduleAliases" => {
          "br" => {
            "public" => {
              "registry" => "private.azurecr.io",
              "modulePath" => "bicep"
            }
          }
        }
      )
    )

    parsed = described_class.new(dependency_files: [module_file, config], source: source).parse

    expect(parsed).to be_empty
  end

  it "supports a configured alias that resolves to public AVM" do
    module_file.content = "module storage 'br/avm:res/storage/storage-account:0.18.0' = { name: 'x' }\n"
    config = Dependabot::DependencyFile.new(
      name: "bicepconfig.json",
      content: JSON.dump(
        "moduleAliases" => {
          "br" => {
            "avm" => {
              "registry" => "mcr.microsoft.com",
              "modulePath" => "bicep/avm"
            }
          }
        }
      )
    )

    parsed = described_class.new(dependency_files: [module_file, config], source: source).parse

    expect(parsed.fetch(0).name).to eq("mcr.microsoft.com/bicep/avm/res/storage/storage-account")
  end

  it "reports config inheritance as an unsupported prototype ambiguity" do
    config = Dependabot::DependencyFile.new(
      name: "bicepconfig.json",
      content: JSON.dump("extends" => "../base.json")
    )

    expect do
      described_class.new(dependency_files: [module_file, config], source: source).parse
    end.to raise_error(Dependabot::DependencyFileNotEvaluatable, /inheritance/)
  end
end
