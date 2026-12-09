# typed: false
# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "dependabot/bicep/file_parser"
require_common_spec "file_parsers/shared_examples_for_file_parsers"

RSpec.describe Dependabot::BicepArtifacts::FileParser do
  let(:source) { Dependabot::Source.new(provider: "github", repo: "owner/repo", directory: directory) }
  let(:directory) { "/infra/app" }
  let(:dependency_files) do
    [
      Dependabot::DependencyFile.new(
        name: "main.bicep",
        content: "module sa 'br/public:avm/res/storage/storage-account:0.9.1' = {}\n",
        directory: directory
      ),
      Dependabot::DependencyFile.new(
        name: "bicepconfig.json",
        content: "{}\n",
        directory: directory,
        support_file: true
      )
    ]
  end
  let(:cli_runner) { instance_double(Dependabot::Bicep::CliRunner) }
  let(:parser) do
    described_class.new(
      dependency_files: dependency_files,
      source: source,
      options: options
    )
  end
  let(:options) { { exclude_paths: ["vendor/**"] } }

  before do
    allow(Dependabot::Bicep::CliRunner).to receive(:new).and_return(cli_runner)
  end

  it "overlays in-memory dependency_files into an isolated workspace and maps occurrence paths" do
    Dir.mktmpdir do |repo_dir|
      FileUtils.mkdir_p(File.join(repo_dir, "infra/app"))
      File.write(File.join(repo_dir, "infra/app/main.bicep"), "// stale on-disk content\n")

      outdated_result = Dependabot::Bicep::CliRunner::OutdatedResult.new(
        schema_version: 1,
        cli_path: "/opt/bicep/bicep",
        exit_status: 0,
        bicep: Dependabot::Bicep::CliRunner::BicepStatus.new(
          running: "0.50.0",
          satisfied: true,
          resolved: "0.50.0",
          download_url: nil
        ),
        dependencies: [
          Dependabot::Bicep::CliRunner::DiscoveredDependency.new(
            kind: "artifacts",
            type: "module",
            name: "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account",
            occurrences: [
              Dependabot::Bicep::CliRunner::DiscoveredOccurrence.new(
                file: "infra/shared/storage.bicep",
                line: 3,
                column: 10,
                raw_reference: "br/public:avm/res/storage/storage-account:0.9.1",
                version: "0.9.1",
                status: "checked",
                reason: nil
              )
            ],
            versions: [
              Dependabot::Bicep::CliRunner::DiscoveredVersion.new(
                version: "0.9.1",
                published_at: "2026-01-10T00:00:00Z"
              ),
              Dependabot::Bicep::CliRunner::DiscoveredVersion.new(
                version: "0.10.0",
                published_at: "2026-02-01T00:00:00Z"
              )
            ]
          )
        ],
        errors: []
      )

      allow(cli_runner).to receive(:discover) do |**kwargs|
        expect(kwargs[:working_directory]).not_to eq(repo_dir)
        expect(File.read(File.join(kwargs[:working_directory], "infra/app/main.bicep")))
          .to eq(dependency_files.first.content)
        expect(kwargs[:entrypoints]).to eq(["infra/app/main.bicep"])
        expect(kwargs[:kind]).to eq("artifacts")
        expect(kwargs[:exclude_patterns]).to eq(["infra/app/vendor/**"])

        [
          Dependabot::Bicep::CliRunner::EntrypointDiscovery.new(
            entrypoints: ["infra/app/main.bicep"],
            result: outdated_result
          )
        ]
      end

      parser_with_repo = described_class.new(
        dependency_files: dependency_files,
        source: source,
        repo_contents_path: repo_dir,
        options: options
      )

      deps = parser_with_repo.parse
      expect(deps.length).to eq(1)
      dep = deps.first
      expect(dep.name).to eq("br:mcr.microsoft.com/bicep/avm/res/storage/storage-account")
      expect(dep.version).to eq("0.9.1")
      expect(dep.package_manager).to eq("bicep_artifacts")
      expect(dep.requirements.first[:file]).to eq("../shared/storage.bicep")
      expect(dep.requirements.first[:requirement]).to eq("0.9.1")
      expect(dep.metadata[:available_versions].map { |v| v["version"] }).to eq(%w(0.9.1 0.10.0))
      expect(dep.metadata[:discovery_groups]).to eq(
        [{ "cli_path" => "/opt/bicep/bicep", "entrypoints" => ["infra/app/main.bicep"] }]
      )
    end
  end

  it "preserves per-cli discovery_groups when conflict splits return multiple CLI paths" do
    dep_a = Dependabot::Bicep::CliRunner::DiscoveredDependency.new(
      kind: "artifacts",
      type: "module",
      name: "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account",
      occurrences: [
        Dependabot::Bicep::CliRunner::DiscoveredOccurrence.new(
          file: "infra/app/a.bicep",
          line: 1,
          column: 1,
          raw_reference: "br/public:avm/res/storage/storage-account:0.9.1",
          version: "0.9.1",
          status: "checked",
          reason: nil
        )
      ],
      versions: [
        Dependabot::Bicep::CliRunner::DiscoveredVersion.new(version: "0.9.1", published_at: nil)
      ]
    )
    dep_b = Dependabot::Bicep::CliRunner::DiscoveredDependency.new(
      kind: "artifacts",
      type: "module",
      name: "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account",
      occurrences: [
        Dependabot::Bicep::CliRunner::DiscoveredOccurrence.new(
          file: "infra/app/b.bicep",
          line: 1,
          column: 1,
          raw_reference: "br/public:avm/res/storage/storage-account:0.9.1",
          version: "0.9.1",
          status: "checked",
          reason: nil
        )
      ],
      versions: [
        Dependabot::Bicep::CliRunner::DiscoveredVersion.new(version: "0.9.1", published_at: nil)
      ]
    )

    result_a = Dependabot::Bicep::CliRunner::OutdatedResult.new(
      schema_version: 1,
      cli_path: "/cache/bicep-0.50.0",
      exit_status: 0,
      bicep: Dependabot::Bicep::CliRunner::BicepStatus.new(
        running: "0.50.0", satisfied: true, resolved: "0.50.0", download_url: nil
      ),
      dependencies: [dep_a],
      errors: []
    )
    result_b = Dependabot::Bicep::CliRunner::OutdatedResult.new(
      schema_version: 1,
      cli_path: "/cache/bicep-0.51.0",
      exit_status: 0,
      bicep: Dependabot::Bicep::CliRunner::BicepStatus.new(
        running: "0.51.0", satisfied: true, resolved: "0.51.0", download_url: nil
      ),
      dependencies: [dep_b],
      errors: []
    )

    allow(cli_runner).to receive(:discover).and_return(
      [
        Dependabot::Bicep::CliRunner::EntrypointDiscovery.new(entrypoints: ["infra/app/a.bicep"], result: result_a),
        Dependabot::Bicep::CliRunner::EntrypointDiscovery.new(entrypoints: ["infra/app/b.bicep"], result: result_b)
      ]
    )

    deps = parser.parse
    expect(deps.length).to eq(1)
    expect(deps.first.metadata[:discovery_groups]).to eq(
      [
        { "cli_path" => "/cache/bicep-0.50.0", "entrypoints" => ["infra/app/a.bicep"] },
        { "cli_path" => "/cache/bicep-0.51.0", "entrypoints" => ["infra/app/b.bicep"] }
      ]
    )
  end

  it "skips dependencies with no checked SemVer occurrences" do
    outdated_result = Dependabot::Bicep::CliRunner::OutdatedResult.new(
      schema_version: 1,
      cli_path: "/opt/bicep/bicep",
      exit_status: 0,
      bicep: Dependabot::Bicep::CliRunner::BicepStatus.new(
        running: "0.50.0",
        satisfied: true,
        resolved: nil,
        download_url: nil
      ),
      dependencies: [
        Dependabot::Bicep::CliRunner::DiscoveredDependency.new(
          kind: "artifacts",
          type: "module",
          name: "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account",
          occurrences: [
            Dependabot::Bicep::CliRunner::DiscoveredOccurrence.new(
              file: "main.bicep",
              line: 1,
              column: 1,
              raw_reference: "br/public:avm/res/storage/storage-account:latest",
              version: "latest",
              status: "skipped",
              reason: "non-semver-tag"
            )
          ],
          versions: []
        )
      ],
      errors: []
    )

    allow(cli_runner).to receive(:discover).and_return(
      [
        Dependabot::Bicep::CliRunner::EntrypointDiscovery.new(
          entrypoints: ["main.bicep"],
          result: outdated_result
        )
      ]
    )

    expect(parser.parse).to eq([])
  end
end
