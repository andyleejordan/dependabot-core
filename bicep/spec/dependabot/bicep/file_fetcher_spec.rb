# typed: false
# frozen_string_literal: true

require "spec_helper"
require "dependabot/bicep/file_fetcher"
require_common_spec "file_fetchers/shared_examples_for_file_fetchers"

RSpec.describe Dependabot::Bicep::FileFetcher do
  let(:credentials) do
    [{
      "type" => "git_source",
      "host" => "github.com",
      "username" => "x-access-token",
      "password" => "token"
    }]
  end
  let(:url) { github_url + "repos/example/repo/contents/" }
  let(:github_url) { "https://api.github.com/" }
  let(:directory) { "/" }
  let(:source) do
    Dependabot::Source.new(
      provider: "github",
      repo: "example/repo",
      directory: directory
    )
  end
  let(:file_fetcher_instance) do
    described_class.new(
      source: source,
      credentials: credentials,
      repo_contents_path: nil
    )
  end

  before { allow(file_fetcher_instance).to receive(:commit).and_return("sha") }

  it_behaves_like "a dependency file fetcher"

  describe ".required_files_in?" do
    it "recognizes Bicep source files" do
      expect(described_class.required_files_in?(["main.bicep"])).to be(true)
      expect(described_class.required_files_in?(["main.bicepparam"])).to be(false)
    end
  end

  describe "#fetch_files" do
    before do
      allow(file_fetcher_instance).to receive_messages(
        allow_beta_ecosystems?: true,
        repo_contents: [
          Dependabot::FileFetchers::RepositoryContent.new(
            name: "main.bicep",
            path: "main.bicep",
            type: "file",
            size: 1
          ),
          Dependabot::FileFetchers::RepositoryContent.new(
            name: "bicepconfig.json",
            path: "bicepconfig.json",
            type: "file",
            size: 1
          ),
          Dependabot::FileFetchers::RepositoryContent.new(
            name: "README.md",
            path: "README.md",
            type: "file",
            size: 1
          )
        ]
      )
      allow(file_fetcher_instance).to receive(:fetch_file_from_host) do |name|
        Dependabot::DependencyFile.new(name: name, content: "")
      end
    end

    it "fetches Bicep source and config files from the configured directory" do
      expect(file_fetcher_instance.fetch_files.map(&:name))
        .to contain_exactly("main.bicep", "bicepconfig.json")
    end
  end
end
