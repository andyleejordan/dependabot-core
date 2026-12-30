# typed: strict
# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "dependabot/bicep/file_updater"
require_common_spec "file_updaters/shared_examples_for_file_updaters"

RSpec.describe Dependabot::Bicep::FileUpdater do
  extend T::Sig

  # rubocop:disable RSpec/ScatteredLet -- Keep each signature with its let.
  sig { returns(T::Array[Dependabot::DependencyFile]) }
  let(:dependency_files) do
    [
      Dependabot::DependencyFile.new(
        name: "main.bicep",
        content: "module sa 'br/public:avm/res/storage/storage-account:0.9.1' = {}\n",
        directory: "/infra/app"
      )
    ]
  end
  sig { returns(Dependabot::Dependency) }
  let(:dependency) do
    Dependabot::Dependency.new(
      name: "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account",
      version: "0.10.0",
      previous_version: "0.9.1",
      requirements: [{ requirement: "0.10.0", file: "main.bicep", groups: [], source: nil }],
      previous_requirements: [{ requirement: "0.9.1", file: "main.bicep", groups: [], source: nil }],
      package_manager: "bicep_artifacts",
      metadata: {
        available_versions: [
          {
            "version" => "0.10.0",
            "target" => "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account:0.10.0",
            "published_at" => "2026-02-01T00:00:00Z"
          }
        ],
        entrypoints: ["infra/app/main.bicep"],
        exclude_patterns: ["vendor/**"],
        directory: "/infra/app"
      }
    )
  end
  sig { returns(Object) }
  let(:cli_runner) { instance_double(Dependabot::Bicep::CliRunner) }
  # rubocop:enable RSpec/ScatteredLet

  before do
    allow(Dependabot::Bicep::CliRunner).to receive(:new).and_return(cli_runner)
  end

  it_behaves_like "a dependency file updater"

  describe "#updated_dependency_files" do
    it "updates files in an isolated temp workspace and emits modified reachable files outside directory" do
      Dir.mktmpdir do |repo_dir|
        FileUtils.mkdir_p(File.join(repo_dir, "infra/app"))
        FileUtils.mkdir_p(File.join(repo_dir, "infra/shared"))
        File.write(File.join(repo_dir, "infra/app/main.bicep"), "module s '../shared/storage.bicep' = {}\n")
        File.write(
          File.join(repo_dir, "infra/shared/storage.bicep"),
          "module sa 'br/public:avm/res/storage/storage-account:0.9.1' = {}\n"
        )

        allow(cli_runner).to receive(:run_update) do |**kwargs|
          expect(kwargs[:entrypoints]).to eq(["infra/app/main.bicep"])
          expect(kwargs[:kind]).to eq("artifact")
          expect(kwargs[:target]).to eq("br:mcr.microsoft.com/bicep/avm/res/storage/storage-account:0.10.0")
          expect(kwargs[:from_version]).to eq("0.9.1")
          expect(kwargs[:exclude_patterns]).to eq(["vendor/**"])

          # Mutate the temp workspace copy, never repo_dir directly
          expect(kwargs[:working_directory]).not_to eq(repo_dir)
          File.write(
            File.join(kwargs[:working_directory], "infra/shared/storage.bicep"),
            "module sa 'br/public:avm/res/storage/storage-account:0.10.0' = {}\n"
          )

          Dependabot::Bicep::CliRunner::UpdateResult.new(
            schema_version: 1,
            changed_files: ["infra/shared/storage.bicep"],
            errors: [],
            exit_status: 0
          )
        end

        updater = described_class.new(
          dependencies: [dependency],
          dependency_files: dependency_files,
          credentials: [],
          repo_contents_path: repo_dir
        )

        updated = updater.updated_dependency_files
        expect(updated.length).to eq(1)
        expect(updated.fetch(0).name).to eq("../shared/storage.bicep")
        expect(updated.fetch(0).directory).to eq("/infra/app")
        expect(updated.fetch(0).content).to include("0.10.0")
        # Original repo_dir remains untouched
        expect(File.read(File.join(repo_dir, "infra/shared/storage.bicep"))).to include("0.9.1")
      end
    end

    it "passes kind 'compiler' and exact version target for bicep_compiler dependencies" do
      cli_dep = Dependabot::Dependency.new(
        name: "bicep",
        version: "0.50.0",
        previous_version: "0.41.2",
        requirements: [{ requirement: "0.50.0", file: "bicepconfig.json", groups: [], source: nil }],
        previous_requirements: [{ requirement: "0.41.2", file: "bicepconfig.json", groups: [], source: nil }],
        package_manager: "bicep_compiler",
        metadata: {
          available_versions: [{ "version" => "0.50.0", "target" => "0.50.0", "published_at" => nil }],
          entrypoints: ["main.bicep"],
          directory: "/"
        }
      )
      files = [
        Dependabot::DependencyFile.new(name: "main.bicep", content: "param x string\n", directory: "/"),
        Dependabot::DependencyFile.new(
          name: "bicepconfig.json",
          content: '{"bicep":{"version":"0.41.2"}}',
          directory: "/"
        )
      ]

      allow(cli_runner).to receive(:run_update) do |**kwargs|
        expect(kwargs[:kind]).to eq("compiler")
        expect(kwargs[:target]).to eq("0.50.0")
        expect(kwargs[:from_version]).to eq("0.41.2")
        File.write(File.join(kwargs[:working_directory], "bicepconfig.json"), '{"bicep":{"version":"0.50.0"}}')
        Dependabot::Bicep::CliRunner::UpdateResult.new(
          schema_version: 1,
          changed_files: ["bicepconfig.json"],
          errors: [],
          exit_status: 0
        )
      end

      updater = described_class.new(dependencies: [cli_dep], dependency_files: files, credentials: [])
      updated = updater.updated_dependency_files
      expect(updated.map(&:name)).to eq(["bicepconfig.json"])
      expect(updated.fetch(0).content).to include("0.50.0")
    end

    it "prefers job exclude_paths over dependency metadata exclude_patterns" do
      allow(cli_runner).to receive(:run_update) do |**kwargs|
        expect(kwargs[:exclude_patterns]).to eq(%w(infra/app/generated/** infra/app/**/*.generated.bicep))
        File.write(
          File.join(kwargs[:working_directory], "infra/app/main.bicep"),
          "module sa 'br/public:avm/res/storage/storage-account:0.10.0' = {}\n"
        )
        Dependabot::Bicep::CliRunner::UpdateResult.new(
          schema_version: 1,
          changed_files: ["infra/app/main.bicep"],
          errors: [],
          exit_status: 0
        )
      end

      updater = described_class.new(
        dependencies: [dependency],
        dependency_files: dependency_files,
        credentials: [],
        options: { exclude_paths: ["generated/**", "*.generated.bicep"] }
      )

      updated = updater.updated_dependency_files
      expect(updated.map(&:name)).to eq(["main.bicep"])
    end

    it "discards partial edits when bicep dependency update fails mid-write" do
      Dir.mktmpdir do |repo_dir|
        FileUtils.mkdir_p(File.join(repo_dir, "infra/app"))
        File.write(
          File.join(repo_dir, "infra/app/main.bicep"),
          "module sa 'br/public:avm/res/storage/storage-account:0.9.1' = {}\n"
        )

        allow(cli_runner).to receive(:run_update) do |**kwargs|
          File.write(File.join(kwargs[:working_directory], "infra/app/main.bicep"), "// partial edit\n")
          raise Dependabot::DependabotError, "write failed on second file"
        end

        updater = described_class.new(
          dependencies: [dependency],
          dependency_files: dependency_files,
          credentials: [],
          repo_contents_path: repo_dir
        )

        expect { updater.updated_dependency_files }.to raise_error(Dependabot::DependabotError, /write failed/)
        expect(File.read(File.join(repo_dir, "infra/app/main.bicep"))).to include("0.9.1")
      end
    end

    it "rejects the whole edit if any path escapes the workspace root" do
      allow(cli_runner).to receive(:run_update) do |**kwargs|
        File.write(
          File.join(kwargs[:working_directory], "infra/app/main.bicep"),
          "module sa 'br/public:avm/res/storage/storage-account:0.10.0' = {}\n"
        )
        Dependabot::Bicep::CliRunner::UpdateResult.new(
          schema_version: 1,
          changed_files: ["../../etc/passwd", "infra/app/main.bicep"],
          errors: [],
          exit_status: 0
        )
      end

      updater = described_class.new(dependencies: [dependency], dependency_files: dependency_files, credentials: [])
      expect { updater.updated_dependency_files }.to raise_error(Dependabot::DependabotError, /outside|invalid/i)
    end

    it "never synthesizes an update target if discovery metadata is missing" do
      dependency.metadata.delete(:available_versions)
      updater = described_class.new(dependencies: [dependency], dependency_files: dependency_files, credentials: [])
      expect { updater.updated_dependency_files }.to raise_error(Dependabot::DependencyFileNotResolvable, /target/)
    end

    it "rediscovers shared references instead of sending a stale --from twice" do
      allow(cli_runner).to receive(:run_update) do |**kwargs|
        File.write(File.join(kwargs.fetch(:working_directory), "infra/app/main.bicep"), "// updated\n")
        Dependabot::Bicep::CliRunner::UpdateResult.new(
          schema_version: 1, changed_files: ["infra/app/main.bicep"], errors: [], exit_status: 0
        )
      end
      occurrence = Dependabot::Bicep::CliRunner::DiscoveredOccurrence.new(
        file: "infra/app/main.bicep",
        line: 1,
        column: 11,
        reference: "#{dependency.name}:0.10.0",
        version: "0.10.0",
        status: "checked"
      )
      artifact = Dependabot::Bicep::CliRunner::DiscoveredDependency.new(
        kind: "artifact", name: dependency.name, type: "module", occurrences: [occurrence], versions: []
      )
      allow(cli_runner).to receive(:run_outdated).and_return(
        Dependabot::Bicep::CliRunner::OutdatedResult.new(
          schema_version: 1, dependencies: [artifact], errors: [], exit_status: 0
        )
      )
      updater = described_class.new(
        dependencies: [dependency, dependency], dependency_files: dependency_files, credentials: []
      )
      expect(updater.updated_dependency_files.map(&:name)).to eq(["main.bicep"])
      expect(cli_runner).to have_received(:run_update).once
      expect(cli_runner).to have_received(:run_outdated).once
    end
  end
end
