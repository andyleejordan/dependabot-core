# typed: strict
# frozen_string_literal: true

require "spec_helper"
require "dependabot/bicep/cli_runner"

RSpec.describe Dependabot::Bicep::CliRunner do
  extend T::Sig

  # rubocop:disable RSpec/ScatteredLet -- Keep each signature with its let.
  sig { returns(Dependabot::Bicep::CliRunner) } # rubocop:disable RSpec/DescribedClass -- Concrete type.
  let(:runner) { described_class.new(cli_path: "/opt/bicep/bicep") }
  sig { returns(Object) }
  let(:ok_status) { instance_double(Dependabot::CommandHelpers::ProcessStatus, exitstatus: 0) }
  sig { returns(Object) }
  let(:fail_status) { instance_double(Dependabot::CommandHelpers::ProcessStatus, exitstatus: 1) }
  # rubocop:enable RSpec/ScatteredLet

  describe "#run_outdated" do
    it "rejects a configuration fallback with no location rather than treating the pin as absent" do
      json = { schemaVersion: 1, dependencies: [], errors: [
        { code: "config-read-failed", message: "Invalid BICEP_TRUSTED_CLOUDS" }
      ] }.to_json
      allow(Dependabot::CommandHelpers).to receive(:capture3_with_timeout).and_return([json, "", fail_status, 0.1])

      expect { runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "compiler") }
        .to raise_error(Dependabot::DependencyFileNotParseable, /config-read-failed/)
    end

    it "rejects incomplete inventories even on a zero exit" do
      [{ dependencies: [] }, { errors: [] }, { dependencies: [], errors: [{}] }].each do |payload|
        allow(Dependabot::CommandHelpers).to receive(:capture3_with_timeout)
          .and_return([payload.merge(schemaVersion: 1).to_json, "", ok_status, 0.1])

        expect do
          runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "compiler")
        end.to raise_error(Dependabot::DependabotError, /Invalid Bicep/)
      end
    end

    it "rejects a shared extension declaration with conflicting resolutions even on a zero exit" do
      json = { schemaVersion: 1, dependencies: [], errors: [
        { code: "ambiguous-dependency", message: "Conflicting resolutions for the same declaration." }
      ] }.to_json
      allow(Dependabot::CommandHelpers).to receive(:capture3_with_timeout).and_return([json, "", ok_status, 0.1])

      expect do
        runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "artifact")
      end.to raise_error(Dependabot::DependencyFileNotResolvable, /ambiguous-dependency/)
    end

    it "parses schemaVersion 1 JSON and keeps stdout separate from stderr" do
      json = {
        schemaVersion: 1,
        dependencies: [
          {
            kind: "artifact",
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
        kind: "artifact",
        exclude_patterns: ["vendor/**"]
      )

      expect(Dependabot::CommandHelpers).to have_received(:capture3_with_timeout).with(
        [
          ["/opt/bicep/bicep", "/opt/bicep/bicep"],
          "dependency", "outdated", "--pattern", "*.bicep", "--pattern", "*.bicepparam",
          "--kind", "artifact",
          "--exclude", "vendor/**",
          "--format", "json",
          { chdir: "/repo" }
        ],
        timeout: Dependabot::CommandHelpers::TIMEOUTS::NETWORK
      )
      artifact = result.dependencies.fetch(0)
      expect(artifact.name).to eq("br:mcr.microsoft.com/bicep/avm/res/storage/storage-account")
      expect(artifact.versions.map(&:version)).to eq(%w(0.9.1 0.10.0))
      expect(artifact.versions.fetch(-1).target)
        .to eq("br:mcr.microsoft.com/bicep/avm/res/storage/storage-account:0.10.0")
    end

    it "passes repeatable --pattern flags when multiple entrypoints are given" do
      ok_json = { schemaVersion: 1, dependencies: [], errors: [] }.to_json

      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return([ok_json, "", ok_status, 0.1])

      runner.run_outdated(
        working_directory: "/repo",
        entrypoints: %w(a.bicep b.bicep infra/app.bicepparam),
        kind: "compiler"
      )

      expect(Dependabot::CommandHelpers).to have_received(:capture3_with_timeout).with(
        [
          ["/opt/bicep/bicep", "/opt/bicep/bicep"],
          "dependency", "outdated",
          "--pattern", "*.bicep", "--pattern", "*.bicepparam",
          "--pattern", "infra/*.bicep", "--pattern", "infra/*.bicepparam",
          "--kind", "compiler",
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
        runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "artifact")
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
          runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "compiler")
        end.to raise_error(Dependabot::DependencyFileNotParseable, /#{code}/)
      end
    end

    it "maps registry-lookup-failed using its code rather than the accompanying diagnostic" do
      bad_response_json = {
        schemaVersion: 1,
        dependencies: [],
        errors: [{ code: "registry-lookup-failed", message: "HTTP 502 from myacr.azurecr.io/mod", location: nil }]
      }.to_json

      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return([bad_response_json, "", fail_status, 0.1])
      expect do
        runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "artifact")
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
        runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "artifact")
      end.to raise_error(Dependabot::PrivateSourceBadResponse, /myacr\.azurecr\.io/)
    end

    it "maps compiler-release-lookup-failed to PrivateSourceBadResponse" do
      err_json = {
        schemaVersion: 1,
        dependencies: [],
        errors: [{ code: "compiler-release-lookup-failed", message: "The release feed did not return a JSON array." }]
      }.to_json

      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return([err_json, "", fail_status, 0.1])
      expect { runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "compiler") }
        .to raise_error(Dependabot::PrivateSourceBadResponse) do |error|
        expect(error.source).to eq("downloads.bicep.azure.com")
      end
    end

    it "raises HelperSubprocessFailed when stdout is not valid JSON" do
      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return(["not json", "unhandled crash", fail_status, 0.1])

      expect do
        runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "artifact")
      end.to raise_error(Dependabot::SharedHelpers::HelperSubprocessFailed, /unhandled crash/)
    end

    it "prefixes leading-dash directory patterns with ./" do
      ok_json = { schemaVersion: 1, dependencies: [], errors: [] }.to_json

      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return([ok_json, "", ok_status, 0.1])

      runner.run_outdated(working_directory: "/repo", entrypoints: ["--app/main.bicep"], kind: "artifact")

      expect(Dependabot::CommandHelpers).to have_received(:capture3_with_timeout).with(
        [
          ["/opt/bicep/bicep", "/opt/bicep/bicep"],
          "dependency", "outdated", "--pattern", "./--app/*.bicep", "--pattern", "./--app/*.bicepparam",
          "--kind", "artifact",
          "--format", "json",
          { chdir: "/repo" }
        ],
        timeout: Dependabot::CommandHelpers::TIMEOUTS::NETWORK
      )
    end
  end

  describe "#run_update" do
    it "rejects partial writes, non-exact pins and unsuccessful exits without diagnostics" do
      ["file-write-failed", "non-exact-compiler-pin", nil].each do |code|
        errors = code ? [{ code: code, message: "Update failed." }] : []
        json = { schemaVersion: 1, changedFiles: ["base/bicepconfig.json"], errors: errors }.to_json
        allow(Dependabot::CommandHelpers).to receive(:capture3_with_timeout).and_return([json, "", fail_status, 0.1])

        expect do
          runner.run_update(
            working_directory: "/repo",
            entrypoints: ["main.bicep"],
            kind: "compiler",
            target: "0.50.24",
            from_version: "0.41.2"
          )
        end.to raise_error(code ? Dependabot::DependencyFileNotResolvable : Dependabot::SharedHelpers::HelperSubprocessFailed)
      end
    end

    it "passes --kind, --target, --from, and --exclude flags and parses changedFiles" do
      ok_json = { schemaVersion: 1, changedFiles: ["shared/storage.bicep"], errors: [] }.to_json

      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return([ok_json, "", ok_status, 0.1])

      result = runner.run_update(
        working_directory: "/repo",
        entrypoints: ["main.bicep"],
        kind: "artifact",
        target: "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account:0.10.0",
        from_version: "0.9.1",
        exclude_patterns: ["vendor/**"]
      )

      expect(Dependabot::CommandHelpers).to have_received(:capture3_with_timeout).with(
        [
          ["/opt/bicep/bicep", "/opt/bicep/bicep"],
          "dependency", "update", "--pattern", "*.bicep", "--pattern", "*.bicepparam",
          "--kind", "artifact",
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
        runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "artifact")
      end.to raise_error(Dependabot::DependabotError, /Failed to execute Bicep CLI.*No such file or directory/)
    end

    it "raises HelperSubprocessFailed when capture3_with_timeout returns timeout status 124" do
      timeout_status = instance_double(Process::Status, exitstatus: 124)
      allow(Dependabot::CommandHelpers)
        .to receive(:capture3_with_timeout)
        .and_return(["", "Command timed out after 120s", timeout_status, 120.0])

      expect do
        runner.run_outdated(working_directory: "/repo", entrypoints: ["main.bicep"], kind: "artifact")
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
          kind: "compiler",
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
          kind: "artifact",
          target: "--help",
          from_version: "0.9.1"
        )
      end.to raise_error(Dependabot::DependabotError, /Invalid Bicep dependency target/)

      expect do
        runner.run_update(
          working_directory: "/repo",
          entrypoints: ["main.bicep"],
          kind: "compiler",
          target: "0.50.0",
          from_version: "--format"
        )
      end.to raise_error(Dependabot::DependabotError, /Invalid Bicep --from version/)
    end
  end
end
