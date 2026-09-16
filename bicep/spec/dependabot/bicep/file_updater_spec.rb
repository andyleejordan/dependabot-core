# typed: false
# frozen_string_literal: true

require "spec_helper"
require "dependabot/bicep/file_updater"
require_common_spec "file_updaters/shared_examples_for_file_updaters"

RSpec.describe Dependabot::Bicep::FileUpdater do
  subject(:updater) do
    described_class.new(
      dependencies: dependencies,
      dependency_files: [dependency_file],
      credentials: []
    )
  end

  let(:dependencies) { [] }
  let(:dependency_file) do
    Dependabot::DependencyFile.new(
      name: "main.bicep",
      content: "module storage 'br/public:avm/res/storage/storage-account:0.18.0' = { name: 'x' }\n"
    )
  end

  it_behaves_like "a dependency file updater"

  it "returns no files when there are no dependency changes" do
    expect(updater.updated_dependency_files).to be_empty
  end

  context "with active replacements" do
    let(:content) do
      <<~BICEP
        // 😀 keep this text unchanged
        module first 'br/public:avm/res/storage/storage-account:0.18.0' = { name: 'first' }
        module second 'br/public:avm/res/storage/storage-account:0.18.1' = { name: 'second' }
      BICEP
    end
    let(:dependency_file) { Dependabot::DependencyFile.new(name: "main.bicep", content: content) }
    let(:first_start) { utf16_offset(content, "0.18.0") }
    let(:second_start) { utf16_offset(content, "0.18.1") }
    let(:first_source) do
      JSON.parse(
        JSON.dump(
          type: "bicep_module",
          version_start_utf16: first_start.to_s,
          version_length_utf16: "6"
        )
      )
    end
    let(:second_source) do
      {
        type: "bicep_module",
        version_start_utf16: second_start.to_s,
        version_length_utf16: "6"
      }
    end
    let(:dependencies) do
      [
        updated_dependency("0.18.0", "0.19.0", first_source),
        updated_dependency("0.18.1", "0.19.0", second_source)
      ]
    end

    def updated_dependency(old_version, new_version, source)
      Dependabot::Dependency.new(
        name: "mcr.microsoft.com/bicep/avm/res/storage/storage-account",
        version: new_version,
        previous_version: old_version,
        package_manager: "bicep",
        requirements: [{
          requirement: new_version,
          file: "main.bicep",
          groups: [],
          source: source
        }],
        previous_requirements: [{
          requirement: old_version,
          file: "main.bicep",
          groups: [],
          source: source
        }]
      )
    end

    def utf16_offset(content, substring)
      content[0...content.index(substring)].encode(Encoding::UTF_16LE).bytesize / 2
    end

    it "updates JSON-round-tripped string keys and parser-style symbol keys" do
      updated_content = updater.updated_dependency_files.fetch(0).content

      expect(updated_content).to include("// 😀 keep this text unchanged")
      expect(updated_content.scan("storage-account:0.19.0").length).to eq(2)
      expect(updated_content).to end_with(
        "module second 'br/public:avm/res/storage/storage-account:0.19.0' = { name: 'second' }\n"
      )
    end

    it "raises explicitly when a required span is missing" do
      first_source.delete("version_start_utf16")

      expect { updater.updated_dependency_files }
        .to raise_error(Dependabot::DependencyFileNotParseable, /Missing .*version_start_utf16/)
    end

    it "raises explicitly when a span is not an integer" do
      first_source["version_start_utf16"] = "not-an-integer"

      expect { updater.updated_dependency_files }
        .to raise_error(Dependabot::DependencyFileNotParseable, /Invalid .*version_start_utf16/)
    end

    it "raises explicitly when a span is not a string" do
      first_source["version_start_utf16"] = first_start

      expect { updater.updated_dependency_files }
        .to raise_error(TypeError, /source version_start_utf16 must be a string/)
    end
  end
end
