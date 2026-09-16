# typed: false
# frozen_string_literal: true

require "spec_helper"
require "dependabot/bicep"

RSpec.describe Dependabot::Bicep do
  let(:source) do
    Dependabot::Source.new(
      provider: "github",
      repo: "example/bicep-project",
      directory: "/"
    )
  end
  let(:dependency_file) do
    Dependabot::DependencyFile.new(
      name: "main.bicep",
      content: fixture("projects", "issue_15952", "main.bicep")
    )
  end

  def updated_files_for(files, tags:)
    response = instance_double(
      Excon::Response,
      status: 200,
      body: JSON.dump("tags" => tags)
    )
    allow(Dependabot::RegistryClient).to receive(:get).and_return(response)

    dependencies = Dependabot::Bicep::FileParser.new(
      dependency_files: files,
      source: source
    ).parse
    updated_dependencies = dependencies.flat_map do |dependency|
      Dependabot::Bicep::UpdateChecker.new(
        dependency: dependency,
        dependency_files: files,
        credentials: []
      ).updated_dependencies(requirements_to_unlock: :own)
    end
    Dependabot::Bicep::FileUpdater.new(
      dependencies: updated_dependencies,
      dependency_files: files,
      credentials: []
    ).updated_dependency_files
  end

  it "updates only the AVM module tag from the original issue" do
    dependency = Dependabot::Bicep::FileParser.new(
      dependency_files: [dependency_file],
      source: source
    ).parse.fetch(0)
    allow(Dependabot::RegistryClient).to receive(:get)
      .with(url: "https://mcr.microsoft.com/v2/bicep/avm/res/storage/storage-account/tags/list")
      .and_return(
        instance_double(
          Excon::Response,
          status: 200,
          body: JSON.dump("tags" => ["0.18.0", "0.9.0", "0.19.0", "0.18.1"])
        )
      )
    updated_dependency = Dependabot::Bicep::UpdateChecker.new(
      dependency: dependency,
      dependency_files: [dependency_file],
      credentials: []
    ).updated_dependencies(requirements_to_unlock: :own).fetch(0)
    updated_file = Dependabot::Bicep::FileUpdater.new(
      dependencies: [updated_dependency],
      dependency_files: [dependency_file],
      credentials: []
    ).updated_dependency_files.fetch(0)

    expect(updated_dependency.version).to eq("0.19.0")
    expect(updated_file.content).to eq(
      dependency_file.content.sub(
        "br/public:avm/res/storage/storage-account:0.18.0",
        "br/public:avm/res/storage/storage-account:0.19.0"
      )
    )
    expect(updated_file.content).to include("Microsoft.Storage/storageAccounts@2023-05-01")
  end

  it "updates repeated alias and explicit references while preserving Unicode and misleading text" do
    content = <<~BICEP
      // 😀 br/public:avm/res/storage/storage-account:9.9.9
      var text = 'br/public:avm/res/storage/storage-account:9.9.9'
      module first 'br/public:avm/res/storage/storage-account:0.18.0' = { name: 'first' }
      module second 'br:mcr.microsoft.com/bicep/avm/res/storage/storage-account:0.18.1' = { name: 'second' }
    BICEP
    file = Dependabot::DependencyFile.new(name: "main.bicep", content: content)

    updated = updated_files_for([file], tags: ["0.18.0", "0.18.1", "0.19.0"]).fetch(0).content

    expect(updated.scan("storage-account:0.19.0").length).to eq(2)
    expect(updated).to include("// 😀 br/public:avm/res/storage/storage-account:9.9.9")
    expect(updated).to include("var text = 'br/public:avm/res/storage/storage-account:9.9.9'")
  end

  it "never downgrades an occurrence already at a newer version" do
    content = <<~BICEP
      module old 'br/public:avm/res/storage/storage-account:0.18.0' = { name: 'old' }
      module current 'br/public:avm/res/storage/storage-account:0.20.0' = { name: 'current' }
    BICEP
    file = Dependabot::DependencyFile.new(name: "main.bicep", content: content)

    updated = updated_files_for([file], tags: ["0.18.0", "0.19.0", "0.20.0"]).fetch(0).content

    expect(updated.scan("storage-account:0.20.0").length).to eq(2)
  end

  it "does not query an overridden private public alias" do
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
    expect(Dependabot::RegistryClient).not_to receive(:get)

    dependencies = Dependabot::Bicep::FileParser.new(
      dependency_files: [dependency_file, config],
      source: source
    ).parse

    expect(dependencies).to be_empty
  end
end
