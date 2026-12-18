# typed: true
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
  let(:source) do
    Dependabot::Source.new(
      provider: "github",
      repo: "owner/repo",
      directory: directory
    )
  end
  let(:directory) { "/" }
  let(:file_fetcher_instance) do
    described_class.new(
      source: source,
      credentials: credentials,
      repo_contents_path: repo_contents_path
    )
  end
  let(:repo_contents_path) { nil }

  before do
    allow(Dependabot::Experiments).to receive(:enabled?).and_call_original
    allow(Dependabot::Experiments).to receive(:enabled?).with(:enable_beta_ecosystems).and_return(true)
  end

  it_behaves_like "a dependency file fetcher"

  describe ".required_files_in?" do
    it "returns true for .bicep and .bicepparam files" do
      expect(described_class.required_files_in?(["main.bicep"])).to be(true)
      expect(described_class.required_files_in?(["prod.bicepparam"])).to be(true)
      expect(described_class.required_files_in?(["bicepconfig.json"])).to be(false)
    end
  end

  describe "#fetch_files" do
    let(:repo_contents_url) { "https://api.github.com/repos/owner/repo/contents/?ref=sha" }

    before do
      allow(file_fetcher_instance).to receive(:commit).and_return("sha")
      stub_request(:get, repo_contents_url).to_return(
        status: 200,
        body: [
          { name: "main.bicep", path: "main.bicep", type: "file", sha: "abc" },
          { name: "prod.bicepparam", path: "prod.bicepparam", type: "file", sha: "def" },
          { name: "bicepconfig.json", path: "bicepconfig.json", type: "file", sha: "ghi" },
          { name: "README.md", path: "README.md", type: "file", sha: "jkl" }
        ].to_json,
        headers: { "content-type" => "application/json" }
      )
      stub_request(:get, "https://api.github.com/repos/owner/repo/contents/main.bicep?ref=sha").to_return(
        status: 200,
        body: { content: Base64.encode64("param location string\n"), encoding: "base64" }.to_json,
        headers: { "content-type" => "application/json" }
      )
      stub_request(:get, "https://api.github.com/repos/owner/repo/contents/prod.bicepparam?ref=sha").to_return(
        status: 200,
        body: { content: Base64.encode64("using './main.bicep'\n"), encoding: "base64" }.to_json,
        headers: { "content-type" => "application/json" }
      )
      stub_request(:get, "https://api.github.com/repos/owner/repo/contents/bicepconfig.json?ref=sha").to_return(
        status: 200,
        body: { content: Base64.encode64("{}\n"), encoding: "base64" }.to_json,
        headers: { "content-type" => "application/json" }
      )
    end

    it "fetches .bicep, .bicepparam, and bicepconfig.json files as normal manifests" do
      files = file_fetcher_instance.files
      expect(files.map(&:name)).to contain_exactly("main.bicep", "prod.bicepparam", "bicepconfig.json")
      config_file = files.find { |f| f.name == "bicepconfig.json" }
      expect(config_file.support_file?).to be(false)
    end

    it "skips symlinked bicepconfig.json entries" do
      stub_request(:get, repo_contents_url).to_return(
        status: 200,
        body: [
          { name: "main.bicep", path: "main.bicep", type: "file", sha: "abc" },
          { name: "bicepconfig.json", path: "bicepconfig.json", type: "symlink", sha: "ghi" }
        ].to_json,
        headers: { "content-type" => "application/json" }
      )

      files = file_fetcher_instance.files
      expect(files.map(&:name)).to eq(["main.bicep"])
    end

    it "raises DependencyFileNotFound when beta ecosystems are disabled" do
      allow(Dependabot::Experiments).to receive(:enabled?).with(:enable_beta_ecosystems).and_return(false)
      expect { file_fetcher_instance.files }.to raise_error(Dependabot::DependencyFileNotFound)
    end
  end
end
