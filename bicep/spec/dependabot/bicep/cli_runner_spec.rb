# typed: true
# frozen_string_literal: true

require "spec_helper"
require "dependabot/bicep/cli_runner"

RSpec.describe Dependabot::Bicep::CliRunner do
  let(:runner) { described_class.new(cli_path: "/opt/bicep/bicep") }
  let(:ok_status) { instance_double(Dependabot::CommandHelpers::ProcessStatus, exitstatus: 0) }
  let(:fail_status) { instance_double(Dependabot::CommandHelpers::ProcessStatus, exitstatus: 1) }

  describe "#run_outdated" do
    it "parses schemaVersion 1 JSON and keeps stdout separate from stderr" do
      json = {
        schemaVersion: 1,
        dependencies: [
          {
            kind: "artifacts",
            type: "module",
            name: "mcr.microsoft.com/bicep/avm/res/storage/storage-account",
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
              {
                version: "0.9.1",
                target: "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account:0.9.1",
                publishedAt: "2026-01-10T00:00:00Z"
              },
              {
                version: "0.10.0",
                target: "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account:0.10.0",
                publishedAt: "2026-02-01T00:00:00Z"
              }
            ]
          }
        ],
        errors: []
      }.to_json

      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return([json, "some warning on stderr\n", ok_status, 0.1])

      result = runner.run_outdated(
        working_directory: "/repo",
        entrypoints: ["main.bicep"],
        kind: "artifacts",
        exclude_patterns: ["vendor/**"]
      )

      expect(Dependabot::CommandHelpers).to have_received(:capture3_with_timeout).with(
        [
          ["/opt/bicep/bicep", "/opt/bicep/bicep"],
          "dependency", "outdated", "main.bicep",
          "--kind", "artifacts",
          "--exclude", "vendor/**",
          "--format", "json",
          { chdir: "/repo" }
        ],
        timeout: Dependabot::CommandHelpers::TIMEOUTS::NETWORK
      )
      expect(result.dependencies.first.name).to eq("mcr.microsoft.com/bicep/avm/res/storage/storage-account")
      expect(result.dependencies.first.versions.map(&:version)).to eq(%w(0.9.1 0.10.0))
      expect(result.dependencies.first.versions.last.target)
        .to eq("br:mcr.microsoft.com/bicep/avm/res/storage/storage-account:0.10.0")
    end

    it "passes repeatable --pattern flags when multiple entrypoints are given" do
      ok_json = { schemaVersion: 1, dependencies: [], errors: [] }.to_json

      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return([ok_json, "", ok_status, 0.1])

      runner.run_outdated(
        working_directory: "/repo",
        entrypoints: %w(a.bicep b.bicep),
        kind: "cli"
      )

      expect(Dependabot::CommandHelpers).to have_received(:capture3_with_timeout).with(
        [
          ["/opt/bicep/bicep", "/opt/bicep/bicep"],
          "dependency", "outdated",
          "--pattern", "a.bicep",
          "--pattern", "b.bicep",
          "--kind", "cli",
          "--format", "json",
          { chdir: "/repo" }
        ],
        timeout: Dependabot::CommandHelpers::TIMEOUTS::NETWORK
      )
    end

    it "maps registry-auth-failed to PrivateSourceAuthenticationFailure" do
      auth_json = {
        schemaVersion: 1,
        dependencies: [],
        errors: [{ code: "registry-auth-failed", message: "Authentication failed for myacr.azurecr.io/mod",
                   location: nil }]
      }.to_json

      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return([auth_json, "auth error\n", fail_status, 0.1])

      expect do
        runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "artifacts")
      end.to raise_error(Dependabot::PrivateSourceAuthenticationFailure, /myacr\.azurecr\.io/)
    end

    it "maps bicep-version-invalid and config-read-failed to DependencyFileNotParseable" do
      %w(bicep-version-invalid config-read-failed).each do |code|
        err_json = {
          schemaVersion: 1,
          dependencies: [],
          errors: [{ code: code, message: "Config error: #{code}", location: { file: "bicepconfig.json" } }]
        }.to_json

        allow(Dependabot::CommandHelpers)
          .to receive(:capture3_with_timeout)
          .and_return([err_json, "", fail_status, 0.1])

        expect do
          runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "cli")
        end.to raise_error(Dependabot::DependencyFileNotParseable, /#{code}/)
      end
    end

    it "maps registry-lookup-failed to PrivateSourceBadResponse or PrivateSourceTimedOut" do
      bad_response_json = {
        schemaVersion: 1,
        dependencies: [],
        errors: [{ code: "registry-lookup-failed", message: "HTTP 502 from myacr.azurecr.io/mod", location: nil }]
      }.to_json

      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return([bad_response_json, "", fail_status, 0.1])
      expect do
        runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "artifacts")
      end.to raise_error(Dependabot::PrivateSourceBadResponse, /myacr\.azurecr\.io/)

      timeout_json = {
        schemaVersion: 1,
        dependencies: [],
        errors: [{ code: "registry-lookup-failed", message: "Request timed out for myacr.azurecr.io/mod",
                   location: nil }]
      }.to_json

      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return([timeout_json, "", fail_status, 0.1])
      expect do
        runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "artifacts")
      end.to raise_error(Dependabot::PrivateSourceTimedOut, /myacr\.azurecr\.io/)
    end

    it "maps cli-release-lookup-failed to PrivateSourceBadResponse" do
      err_json = {
        schemaVersion: 1,
        dependencies: [],
        errors: [{ code: "cli-release-lookup-failed", message: "Failed to query downloads.bicep.azure.com",
                   location: nil }]
      }.to_json

      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return([err_json, "", fail_status, 0.1])
      expect do
        runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "cli")
      end.to raise_error(Dependabot::PrivateSourceBadResponse, /downloads\.bicep\.azure\.com/)
    end

    it "raises HelperSubprocessFailed when stdout is not valid JSON" do
      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return(["not json", "unhandled crash", fail_status, 0.1])

      expect do
        runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "artifacts")
      end.to raise_error(Dependabot::SharedHelpers::HelperSubprocessFailed, /unhandled crash/)
    end

    it "prefixes leading-dash single entrypoints with ./ to prevent option injection" do
      ok_json = { schemaVersion: 1, dependencies: [], errors: [] }.to_json

      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return([ok_json, "", ok_status, 0.1])

      runner.run_outdated(working_directory: "/repo", entrypoints: ["--evil.bicep"], kind: "artifacts")

      expect(Dependabot::CommandHelpers).to have_received(:capture3_with_timeout).with(
        [
          ["/opt/bicep/bicep", "/opt/bicep/bicep"],
          "dependency", "outdated", "./--evil.bicep",
          "--kind", "artifacts",
          "--format", "json",
          { chdir: "/repo" }
        ],
        timeout: Dependabot::CommandHelpers::TIMEOUTS::NETWORK
      )
    end
  end

  describe "#run_update" do
    it "passes --kind, --target, --from, and --exclude flags and parses changedFiles" do
      ok_json = { schemaVersion: 1, changedFiles: ["shared/storage.bicep"], errors: [] }.to_json

      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return([ok_json, "", ok_status, 0.1])

      result = runner.run_update(
        working_directory: "/repo",
        entrypoints: ["main.bicep"],
        kind: "artifacts",
        target: "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account:0.10.0",
        from_version: "0.9.1",
        exclude_patterns: ["vendor/**"]
      )

      expect(Dependabot::CommandHelpers).to have_received(:capture3_with_timeout).with(
        [
          ["/opt/bicep/bicep", "/opt/bicep/bicep"],
          "dependency", "update", "main.bicep",
          "--kind", "artifacts",
          "--target", "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account:0.10.0",
          "--from", "0.9.1",
          "--exclude", "vendor/**",
          "--format", "json",
          { chdir: "/repo" }
        ],
        timeout: Dependabot::CommandHelpers::TIMEOUTS::NETWORK
      )
      expect(result.changed_files).to eq(["shared/storage.bicep"])
    end

    it "raises DependabotError when capture3_with_timeout reports a spawn failure (nil process)" do
      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return(["", "No such file or directory - /opt/bicep/bicep", nil, 0.0])

      expect do
        runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "artifacts")
      end.to raise_error(Dependabot::DependabotError, /Failed to execute Bicep CLI.*No such file or directory/)
    end

    it "raises HelperSubprocessFailed when capture3_with_timeout returns timeout status 124" do
      timeout_status = instance_double(Process::Status, exitstatus: 124)
      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return(["", "Command timed out after 120s", timeout_status, 120.0])

      expect do
        runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "artifacts")
      end.to raise_error(Dependabot::SharedHelpers::HelperSubprocessFailed, /exit 124.*Command timed out/)
    end

    it "maps update resolution errors like no-matching-occurrences to DependencyFileNotResolvable" do
      err_json = {
        schemaVersion: 1,
        changedFiles: [],
        errors: [{ code: "no-matching-occurrences", message: "No occurrences matched.", location: nil }]
      }.to_json

      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return([err_json, "", fail_status, 0.1])

      expect do
        runner.run_update(
          working_directory: "/repo",
          entrypoints: ["main.bicep"],
          kind: "cli",
          target: "0.51.0",
          from_version: "0.50.0"
        )
      end.to raise_error(Dependabot::DependencyFileNotResolvable, /\[no-matching-occurrences\] No occurrences matched/)
    end

    it "rejects leading-dash target and --from values" do
      expect do
        runner.run_update(
          working_directory: "/repo",
          entrypoints: ["main.bicep"],
          kind: "artifacts",
          target: "--help"
        )
      end.to raise_error(Dependabot::DependabotError, /Invalid Bicep dependency target/)

      expect do
        runner.run_update(
          working_directory: "/repo",
          entrypoints: ["main.bicep"],
          kind: "cli",
          target: "0.50.0",
          from_version: "--format"
        )
      end.to raise_error(Dependabot::DependabotError, /Invalid Bicep --from version/)
    end
  end
end
