# typed: strict
# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "dependabot/bicep/cli_installer"

RSpec.describe Dependabot::Bicep::CliInstaller do
  describe "#default_cli_path" do
    it "prefers BICEP_CLI_PATH when set" do
      allow(ENV).to receive(:fetch).with("BICEP_CLI_PATH", "").and_return("/custom/bin/bicep")
      expect(described_class.new.default_cli_path).to eq("/custom/bin/bicep")
    end
  end

  describe "#ensure_version" do
    it "raises ToolVersionNotSupported with bicep-cli hint when resolved version is below minimum supported version" do
      installer = described_class.new
      url = "https://downloads.bicep.azure.com/releases/v0.41.2/bicep-linux-x64"
      expect { installer.ensure_version(resolved_version: "0.41.2", download_url: url) }
        .to raise_error(Dependabot::ToolVersionNotSupported) do |error|
          expect(error.tool_name).to eq("Bicep")
          expect(error.detected_version).to eq("0.41.2")
          expect(error.supported_versions).to eq(">= #{Dependabot::Bicep::MINIMUM_SUPPORTED_CLI_VERSION}")
          expect(error.message).to include("bicep-cli")
        end
    end

    it "raises DependabotError when resolved version is not a valid SemVer" do
      installer = described_class.new
      expect do
        installer.ensure_version(
          resolved_version: "../../evil",
          download_url: "https://downloads.bicep.azure.com/releases/v0.50.0/bicep-linux-x64"
        )
      end.to raise_error(Dependabot::DependabotError, /Invalid Bicep CLI version/)
    end

    it "rejects untrusted download URLs" do
      installer = described_class.new
      expect do
        installer.ensure_version(
          resolved_version: "0.50.0",
          download_url: "https://evil.example.com/bicep"
        )
      end.to raise_error(Dependabot::DependabotError, /Untrusted Bicep CLI download URL/)
    end

    it "downloads and caches a supported Bicep binary" do
      Dir.mktmpdir do |cache_dir|
        installer = described_class.new(cache_dir: cache_dir)
        url = "https://downloads.bicep.azure.com/releases/v0.50.0/bicep-linux-x64"
        stub_request(:get, url).to_return(status: 200, body: "#!/bin/sh\necho ok\n")

        path = installer.ensure_version(resolved_version: "0.50.0", download_url: url)
        expect(File.executable?(path)).to be(true)
        expect(File.read(path)).to include("echo ok")

        # Second call uses cache without re-fetching
        expect(installer.ensure_version(resolved_version: "0.50.0", download_url: url)).to eq(path)
        expect(WebMock).to have_requested(:get, url).once
      end
    end
  end
end
