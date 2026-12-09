# typed: false
# frozen_string_literal: true

require "spec_helper"
require "dependabot/bicep/file_parser"

RSpec.describe Dependabot::BicepCli::FileParser do
  let(:source) { Dependabot::Source.new(provider: "github", repo: "owner/repo", directory: "/") }
  let(:dependency_files) do
    [
      Dependabot::DependencyFile.new(name: "main.bicep", content: "param x string\n", directory: "/"),
      Dependabot::DependencyFile.new(
        name: "bicepconfig.json",
        content: '{"bicep":{"version":"0.41.2"}}',
        directory: "/",
        support_file: true
      )
    ]
  end
  let(:cli_runner) { instance_double(Dependabot::Bicep::CliRunner) }

  before do
    allow(Dependabot::Bicep::CliRunner).to receive(:new).and_return(cli_runner)
  end

  it "parses bicep_cli dependencies with kind 'cli'" do
    outdated_result = Dependabot::Bicep::CliRunner::OutdatedResult.new(
      schema_version: 1,
      cli_path: "/opt/bicep/bicep",
      exit_status: 0,
      bicep: Dependabot::Bicep::CliRunner::BicepStatus.new(
        running: "0.50.0",
        satisfied: false,
        resolved: "0.41.2",
        download_url: nil
      ),
      dependencies: [
        Dependabot::Bicep::CliRunner::DiscoveredDependency.new(
          kind: "cli",
          type: "cli",
          name: "bicep",
          occurrences: [
            Dependabot::Bicep::CliRunner::DiscoveredOccurrence.new(
              file: "bicepconfig.json",
              line: 1,
              column: 1,
              raw_reference: "=0.41.2",
              version: "0.41.2",
              status: "checked",
              reason: nil
            )
          ],
          versions: [
            Dependabot::Bicep::CliRunner::DiscoveredVersion.new(
              version: "0.41.2",
              published_at: "2026-01-01T00:00:00Z"
            ),
            Dependabot::Bicep::CliRunner::DiscoveredVersion.new(
              version: "0.50.0",
              published_at: "2026-02-01T00:00:00Z"
            )
          ]
        )
      ],
      errors: []
    )

    allow(cli_runner).to receive(:discover).with(
      working_directory: kind_of(String),
      entrypoints: ["main.bicep"],
      kind: "cli",
      exclude_patterns: []
    ).and_return([
      Dependabot::Bicep::CliRunner::EntrypointDiscovery.new(
        entrypoints: ["main.bicep"],
        result: outdated_result
      )
    ])

    parser = described_class.new(dependency_files: dependency_files, source: source)
    deps = parser.parse
    expect(deps.length).to eq(1)
    expect(deps.first.name).to eq("bicep")
    expect(deps.first.version).to eq("0.41.2")
    expect(deps.first.package_manager).to eq("bicep_cli")
    expect(deps.first.requirements.first[:file]).to eq("bicepconfig.json")
  end
end
