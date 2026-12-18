# typed: false
# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "dependabot/bicep/file_updater"
require_common_spec "file_updaters/shared_examples_for_file_updaters"

RSpec.describe Dependabot::Bicep::FileUpdater do
  let(:dependency_files) do
    [
      Dependabot::DependencyFile.new(
        name: "main.bicep",
        content: "module sa 'br/public:avm/res/storage/storage-account:0.9.1' = {}\n",
        directory: "/infra/app"
      )
    ]
  end
  let(:dependency) do
    Dependabot::Dependency.new(
      name: "mcr.microsoft.com/bicep/avm/res/storage/storage-account",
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
  let(:cli_runner) { instance_double(Dependabot::Bicep::CliRunner) }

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
          expect(kwargs[:kind]).to eq("artifacts")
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
        expect(updated.first.name).to eq("../shared/storage.bicep")
        expect(updated.first.directory).to eq("/infra/app")
        expect(updated.first.content).to include("0.10.0")
        # Original repo_dir remains untouched
        expect(File.read(File.join(repo_dir, "infra/shared/storage.bicep"))).to include("0.9.1")
      end
    end

    it "passes kind 'cli' and exact version target for bicep_cli dependencies" do
      cli_dep = Dependabot::Dependency.new(
        name: "bicep",
        version: "0.50.0",
        previous_version: "0.41.2",
        requirements: [{ requirement: "0.50.0", file: "bicepconfig.json", groups: [], source: nil }],
        previous_requirements: [{ requirement: "0.41.2", file: "bicepconfig.json", groups: [], source: nil }],
        package_manager: "bicep_cli",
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
        expect(kwargs[:kind]).to eq("cli")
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
      expect(updated.first.content).to include("0.50.0")
    end

    it "prefers job exclude_paths over dependency metadata exclude_patterns" do
      allow(cli_runner).to receive(:run_update) do |**kwargs|
        expect(kwargs[:exclude_patterns]).to eq(["infra/app/generated/**"])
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
        options: { exclude_paths: ["infra/app/generated/**"] }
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

    it "ignores changed_files paths that escape the workspace root" do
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
      updated = updater.updated_dependency_files
      expect(updated.map(&:name)).to eq(["main.bicep"])
    end
  end
end
