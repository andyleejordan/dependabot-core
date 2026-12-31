# typed: strict
# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "dependabot/bicep/file_parser"
require_common_spec "file_parsers/shared_examples_for_file_parsers"

RSpec.describe Dependabot::Bicep::FileParser do
  extend T::Sig

  # rubocop:disable RSpec/ScatteredLet -- Keep each signature with its let.
  sig { returns(Dependabot::Source) }
  let(:source) { Dependabot::Source.new(provider: "github", repo: "owner/repo", directory: directory) }
  sig { returns(String) }
  let(:directory) { "/infra/app" }
  sig { returns(T::Array[Dependabot::DependencyFile]) }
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
  sig { returns(Object) }
  let(:cli_runner) { instance_double(Dependabot::Bicep::CliRunner) }
  sig { returns(Dependabot::FileParsers::Base) }
  let(:parser) do
    described_class.new(
      dependency_files: dependency_files,
      source: source,
      options: options
    )
  end
  sig { returns(T::Hash[Symbol, T::Array[String]]) }
  let(:options) { { exclude_paths: ["vendor/", "/shared/private/**", "legacy", "*.generated.bicep"] } }
  # rubocop:enable RSpec/ScatteredLet

  before do
    allow(Dependabot::Bicep::CliRunner).to receive(:new).and_return(cli_runner)
  end

  it "does not expose a symlinked config to discovery even when the entrypoint matches" do
    Dir.mktmpdir do |repo_dir|
      FileUtils.mkdir_p(File.join(repo_dir, "infra/app"))
      main = dependency_files.fetch(0)
      File.write(File.join(repo_dir, "infra/app/main.bicep"), main.decoded_content)
      File.symlink("main.bicep", File.join(repo_dir, "infra/app/bicepconfig.json"))

      allow(cli_runner).to receive(:run_outdated) do |**kwargs|
        expect(File.exist?(File.join(kwargs[:working_directory], "infra/app/bicepconfig.json"))).to be(false)
        Dependabot::Bicep::CliRunner::OutdatedResult.new(
          schema_version: 1, exit_status: 0, dependencies: [], errors: []
        )
      end

      described_class.new(dependency_files: [main], source: source, repo_contents_path: repo_dir).parse
    end
  end

  it "overlays in-memory dependency_files into an isolated workspace and maps occurrence paths" do
    dependency_files << Dependabot::DependencyFile.new(
      name: "../shared/storage.bicep",
      directory: directory,
      content: "// earlier grouped edit\n"
    )
    Dir.mktmpdir do |repo_dir|
      FileUtils.mkdir_p(File.join(repo_dir, "infra/app"))
      File.write(File.join(repo_dir, "infra/app/main.bicep"), "// stale on-disk content\n")

      outdated_result = Dependabot::Bicep::CliRunner::OutdatedResult.new(
        schema_version: 1,
        exit_status: 0,
        dependencies: [
          Dependabot::Bicep::CliRunner::DiscoveredDependency.new(
            kind: "artifact",
            type: "module",
            name: "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account",
            occurrences: [
              Dependabot::Bicep::CliRunner::DiscoveredOccurrence.new(
                file: "infra/shared/storage.bicep",
                line: 3,
                column: 10,
                reference: "br/public:avm/res/storage/storage-account:0.9.1",
                version: "0.9.1",
                status: "checked",
                reason: nil
              )
            ],
            versions: [
              Dependabot::Bicep::CliRunner::DiscoveredVersion.new(
                version: "0.9.1",
                target: "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account:0.9.1",
                published_at: "2026-01-10T00:00:00Z"
              ),
              Dependabot::Bicep::CliRunner::DiscoveredVersion.new(
                version: "0.10.0",
                target: "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account:0.10.0",
                published_at: "2026-02-01T00:00:00Z"
              )
            ]
          )
        ],
        errors: []
      )

      allow(cli_runner).to receive(:run_outdated) do |**kwargs|
        expect(kwargs[:working_directory]).not_to eq(repo_dir)
        expect(File.read(File.join(kwargs[:working_directory], "infra/app/main.bicep")))
          .to eq(dependency_files.fetch(0).content)
        expect(File.read(File.join(kwargs[:working_directory], "infra/shared/storage.bicep")))
          .to eq("// earlier grouped edit\n")
        expect(kwargs[:entrypoints]).to eq(["infra/app/main.bicep"])
        expect(kwargs[:kind]).to eq("artifact")
        expect(kwargs[:exclude_patterns]).to eq(
          %w(infra/app/vendor/** shared/private/** infra/app/legacy infra/app/legacy/** infra/app/**/*.generated.bicep)
        )

        outdated_result
      end

      parser_with_repo = described_class.new(
        dependency_files: dependency_files,
        source: source,
        repo_contents_path: repo_dir,
        options: options
      )

      deps = parser_with_repo.parse
      expect(deps.length).to eq(1)
      dep = deps.fetch(0)
      expect(dep.name).to eq("br:mcr.microsoft.com/bicep/avm/res/storage/storage-account")
      expect(dep.version).to eq("0.9.1")
      expect(dep.package_manager).to eq("bicep_artifact")
      expect(dep.requirements.fetch(0).file).to eq("../shared/storage.bicep")
      expect(dep.requirements.fetch(0).requirement).to eq("0.9.1")
      expect(dep.metadata[:available_versions]).to contain_exactly(
        hash_including("version" => "0.9.1"),
        hash_including(
          "version" => "0.10.0",
          "target" => "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account:0.10.0",
          "published_at" => "2026-02-01T00:00:00Z"
        )
      )
      expect(dep.metadata[:entrypoints]).to eq(["infra/app/main.bicep"])
    end
  end

  it "skips dependencies with only unsupported occurrences" do
    outdated_result = Dependabot::Bicep::CliRunner::OutdatedResult.new(
      schema_version: 1,
      exit_status: 0,
      dependencies: [
        Dependabot::Bicep::CliRunner::DiscoveredDependency.new(
          kind: "artifact",
          type: "module",
          name: "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account",
          occurrences: [
            Dependabot::Bicep::CliRunner::DiscoveredOccurrence.new(
              file: "main.bicep",
              line: 1,
              column: 1,
              reference: "br/public:avm/res/storage/storage-account:latest",
              version: "latest",
              status: "unsupported",
              reason: "non-comparable-tag"
            )
          ],
          versions: []
        )
      ],
      errors: []
    )

    allow(cli_runner).to receive(:run_outdated).and_return(outdated_result)

    expect(parser.parse).to eq([])
  end
end
