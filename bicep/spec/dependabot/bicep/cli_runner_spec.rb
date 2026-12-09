# typed: true
# frozen_string_literal: true

require "spec_helper"
require "dependabot/bicep/cli_runner"

RSpec.describe Dependabot::Bicep::CliRunner do
  let(:installer) { instance_double(Dependabot::Bicep::CliInstaller, default_cli_path: "/opt/bicep/bicep") }
  let(:runner) { described_class.new(installer: installer) }
  let(:ok_status) { instance_double(Process::Status, exitstatus: 0) }
  let(:fail_status) { instance_double(Process::Status, exitstatus: 1) }

  describe "#discover" do
    it "parses schemaVersion 1 JSON and keeps stdout separate from stderr" do
      json = {
        schemaVersion: 1,
        bicep: {
          running: "0.50.0",
          constraints: [{ constraint: "0.50.0", declaredIn: ["bicepconfig.json"] }],
          satisfied: true,
          resolved: "0.50.0",
          downloadUrl: "https://downloads.bicep.azure.com/releases/v0.50.0/bicep-linux-x64"
        },
        dependencies: [
          {
            kind: "artifacts",
            type: "module",
            name: "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account",
            occurrences: [
              {
                location: { file: "main.bicep", line: 1, column: 15 },
                reference: "br/public:avm/res/storage/storage-account:0.9.1",
                version: "0.9.1",
                status: "checked",
                reason: nil
              }
            ],
            versions: [
              { version: "0.9.1", publishedAt: "2026-01-10T00:00:00Z" },
              { version: "0.10.0", publishedAt: "2026-02-01T00:00:00Z" }
            ]
          }
        ],
        errors: []
      }.to_json

      allow(Open3).to receive(:capture3).and_return([json, "some warning on stderr\n", ok_status])

      discoveries = runner.discover(
        working_directory: "/repo",
        entrypoints: ["main.bicep"],
        kind: "artifacts",
        exclude_patterns: ["vendor/**"]
      )

      expect(Open3).to have_received(:capture3).with(
        "/opt/bicep/bicep dependency outdated main.bicep --kind artifacts --exclude vendor/\\*\\* --format json",
        chdir: "/repo"
      )
      expect(discoveries.length).to eq(1)
      result = discoveries.first.result
      expect(result.bicep.running).to eq("0.50.0")
      expect(result.dependencies.first.name).to eq("br:mcr.microsoft.com/bicep/avm/res/storage/storage-account")
      expect(result.dependencies.first.versions.map(&:version)).to eq(%w(0.9.1 0.10.0))
    end

    it "bootstraps to the resolved CLI binary when bicep_artifacts has satisfied == false" do
      initial_json = {
        schemaVersion: 1,
        bicep: {
          running: "0.51.0",
          constraints: [{ constraint: "0.50.0", declaredIn: ["bicepconfig.json"] }],
          satisfied: false,
          resolved: "0.50.0",
          downloadUrl: "https://downloads.bicep.azure.com/releases/v0.50.0/bicep-linux-x64"
        },
        dependencies: [],
        errors: []
      }.to_json

      pinned_json = {
        schemaVersion: 1,
        bicep: {
          running: "0.50.0",
          constraints: [{ constraint: "0.50.0", declaredIn: ["bicepconfig.json"] }],
          satisfied: true,
          resolved: "0.50.0",
          downloadUrl: "https://downloads.bicep.azure.com/releases/v0.50.0/bicep-linux-x64"
        },
        dependencies: [],
        errors: []
      }.to_json

      allow(installer).to receive(:ensure_version).and_return("/tmp/bicep-0.50.0")
      allow(Open3).to receive(:capture3).with(
        "/opt/bicep/bicep dependency outdated main.bicep --kind artifacts --format json",
        chdir: "/repo"
      ).and_return([initial_json, "", ok_status])
      allow(Open3).to receive(:capture3).with(
        "/tmp/bicep-0.50.0 dependency outdated main.bicep --kind artifacts --format json",
        chdir: "/repo"
      ).and_return([pinned_json, "", ok_status])

      discoveries = runner.discover(
        working_directory: "/repo",
        entrypoints: ["main.bicep"],
        kind: "artifacts"
      )

      expect(installer).to have_received(:ensure_version).with(
        resolved_version: "0.50.0",
        download_url: "https://downloads.bicep.azure.com/releases/v0.50.0/bicep-linux-x64"
      )
      expect(discoveries.first.result.cli_path).to eq("/tmp/bicep-0.50.0")
      expect(discoveries.first.result.bicep.running).to eq("0.50.0")
    end

    it "retries per entrypoint on bicep-version-conflict across multiple entrypoints" do
      conflict_json = {
        schemaVersion: 1,
        bicep: { running: "0.51.0", constraints: [], satisfied: false, resolved: nil, downloadUrl: nil },
        dependencies: [],
        errors: [{ code: "bicep-version-conflict", message: "Conflicting bicep.version constraints", location: nil }]
      }.to_json

      single_ok = {
        schemaVersion: 1,
        bicep: { running: "0.51.0", constraints: [], satisfied: true, resolved: "0.51.0", downloadUrl: nil },
        dependencies: [],
        errors: []
      }.to_json

      allow(Open3).to receive(:capture3).with(
        "/opt/bicep/bicep dependency outdated --pattern a.bicep --pattern b.bicep --kind cli --format json",
        chdir: "/repo"
      ).and_return([conflict_json, "Error: conflict\n", fail_status])
      allow(Open3).to receive(:capture3).with(
        "/opt/bicep/bicep dependency outdated a.bicep --kind cli --format json",
        chdir: "/repo"
      ).and_return([single_ok, "", ok_status])
      allow(Open3).to receive(:capture3).with(
        "/opt/bicep/bicep dependency outdated b.bicep --kind cli --format json",
        chdir: "/repo"
      ).and_return([single_ok, "", ok_status])

      discoveries = runner.discover(
        working_directory: "/repo",
        entrypoints: %w(a.bicep b.bicep),
        kind: "cli"
      )

      expect(discoveries.map(&:entrypoints)).to eq([["a.bicep"], ["b.bicep"]])
    end

    it "maps registry-auth-failed to PrivateSourceAuthenticationFailure" do
      auth_json = {
        schemaVersion: 1,
        bicep: { running: "0.50.0", constraints: [], satisfied: true, resolved: nil, downloadUrl: nil },
        dependencies: [],
        errors: [{ code: "registry-auth-failed", message: "Authentication failed for myacr.azurecr.io/mod",
                   location: nil }]
      }.to_json

      allow(Open3).to receive(:capture3).and_return([auth_json, "auth error\n", fail_status])

      expect do
        runner.discover(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "artifacts")
      end.to raise_error(Dependabot::PrivateSourceAuthenticationFailure, /myacr\.azurecr\.io/)
    end

    it "maps bicep-version-invalid to DependencyFileNotParseable" do
      err_json = {
        schemaVersion: 1,
        bicep: { running: "0.50.0", constraints: [], satisfied: false, resolved: nil, downloadUrl: nil },
        dependencies: [],
        errors: [{ code: "bicep-version-invalid", message: "Invalid bicep.version constraint",
                   location: { file: "bicepconfig.json" } }]
      }.to_json

      allow(Open3).to receive(:capture3).and_return([err_json, "", fail_status])

      expect do
        runner.discover(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "cli")
      end.to raise_error(Dependabot::DependencyFileNotParseable, /Invalid bicep\.version constraint/)
    end

    it "maps registry-lookup-failed to PrivateSourceBadResponse or PrivateSourceTimedOut" do
      bad_response_json = {
        schemaVersion: 1,
        bicep: { running: "0.50.0", constraints: [], satisfied: true, resolved: nil, downloadUrl: nil },
        dependencies: [],
        errors: [{ code: "registry-lookup-failed", message: "HTTP 502 from myacr.azurecr.io/mod", location: nil }]
      }.to_json

      allow(Open3).to receive(:capture3).and_return([bad_response_json, "", fail_status])
      expect do
        runner.discover(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "artifacts")
      end.to raise_error(Dependabot::PrivateSourceBadResponse, /myacr\.azurecr\.io/)

      timeout_json = {
        schemaVersion: 1,
        bicep: { running: "0.50.0", constraints: [], satisfied: true, resolved: nil, downloadUrl: nil },
        dependencies: [],
        errors: [{ code: "registry-lookup-failed", message: "Request timed out for myacr.azurecr.io/mod",
                   location: nil }]
      }.to_json

      allow(Open3).to receive(:capture3).and_return([timeout_json, "", fail_status])
      expect do
        runner.discover(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "artifacts")
      end.to raise_error(Dependabot::PrivateSourceTimedOut, /myacr\.azurecr\.io/)
    end

    it "maps cli-release-lookup-failed to PrivateSourceBadResponse" do
      err_json = {
        schemaVersion: 1,
        bicep: { running: "0.50.0", constraints: [], satisfied: true, resolved: nil, downloadUrl: nil },
        dependencies: [],
        errors: [{ code: "cli-release-lookup-failed", message: "Failed to query downloads.bicep.azure.com",
                   location: nil }]
      }.to_json

      allow(Open3).to receive(:capture3).and_return([err_json, "", fail_status])
      expect do
        runner.discover(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "cli")
      end.to raise_error(Dependabot::PrivateSourceBadResponse, /downloads\.bicep\.azure\.com/)
    end

    it "raises HelperSubprocessFailed when stdout is not valid JSON" do
      allow(Open3).to receive(:capture3).and_return(["not json", "unhandled crash", fail_status])

      expect do
        runner.discover(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "artifacts")
      end.to raise_error(Dependabot::SharedHelpers::HelperSubprocessFailed, /unhandled crash/)
    end

    it "prefixes leading-dash single entrypoints with ./ to prevent option injection" do
      ok_json = {
        schemaVersion: 1,
        bicep: { running: "0.50.0", constraints: [], satisfied: true, resolved: nil, downloadUrl: nil },
        dependencies: [],
        errors: []
      }.to_json

      allow(Open3).to receive(:capture3).and_return([ok_json, "", ok_status])

      runner.discover(working_directory: "/repo", entrypoints: ["--evil.bicep"], kind: "artifacts")

      expect(Open3).to have_received(:capture3).with(
        "/opt/bicep/bicep dependency outdated ./--evil.bicep --kind artifacts --format json",
        chdir: "/repo"
      )
    end
  end

  describe "#run_update" do
    it "rejects leading-dash target dependency and --from values" do
      expect do
        runner.run_update(working_directory: "/repo", entrypoints: ["main.bicep"], target_dependency: "--help")
      end.to raise_error(Dependabot::DependabotError, /Invalid Bicep dependency target/)

      expect do
        runner.run_update(
          working_directory: "/repo",
          entrypoints: ["main.bicep"],
          target_dependency: "bicep@0.50.0",
          from_version: "--format"
        )
      end.to raise_error(Dependabot::DependabotError, /Invalid Bicep --from version/)
    end
  end
end
