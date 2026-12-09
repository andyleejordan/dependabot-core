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
      name: "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account",
      version: "0.10.0",
      previous_version: "0.9.1",
      requirements: [{ requirement: "0.10.0", file: "main.bicep", groups: [], source: nil }],
      previous_requirements: [{ requirement: "0.9.1", file: "main.bicep", groups: [], source: nil }],
      package_manager: "bicep_artifacts",
      metadata: {
        cli_path: "/opt/bicep/bicep",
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
          expect(kwargs[:cli_path]).to eq("/opt/bicep/bicep")
          expect(kwargs[:entrypoints]).to eq(["infra/app/main.bicep"])
          expect(kwargs[:target_dependency]).to eq("br:mcr.microsoft.com/bicep/avm/res/storage/storage-account:0.10.0")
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
            updated_files: ["infra/shared/storage.bicep"],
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

    it "formats bicep_cli dependency specs as bicep@<version>" do
      cli_dep = Dependabot::Dependency.new(
        name: "bicep",
        version: "0.50.0",
        previous_version: "0.41.2",
        requirements: [{ requirement: "0.50.0", file: "bicepconfig.json", groups: [], source: nil }],
        previous_requirements: [{ requirement: "0.41.2", file: "bicepconfig.json", groups: [], source: nil }],
        package_manager: "bicep_cli",
        metadata: { cli_path: "/opt/bicep/bicep", entrypoints: ["main.bicep"], directory: "/" }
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
        expect(kwargs[:target_dependency]).to eq("bicep@0.50.0")
        expect(kwargs[:from_version]).to eq("0.41.2")
        File.write(File.join(kwargs[:working_directory], "bicepconfig.json"), '{"bicep":{"version":"0.50.0"}}')
        Dependabot::Bicep::CliRunner::UpdateResult.new(
          schema_version: 1,
          updated_files: ["bicepconfig.json"],
          errors: [],
          exit_status: 0
        )
      end

      updater = described_class.new(dependencies: [cli_dep], dependency_files: files, credentials: [])
      updated = updater.updated_dependency_files
      expect(updated.map(&:name)).to eq(["bicepconfig.json"])
      expect(updated.first.content).to include("0.50.0")
    end

    it "invokes run_update once per conflict-split discovery group and prefers job exclude_paths" do
      split_dep = Dependabot::Dependency.new(
        name: "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account",
        version: "0.10.0",
        previous_version: "0.9.1",
        requirements: [{ requirement: "0.10.0", file: "a.bicep", groups: [], source: nil }],
        previous_requirements: [{ requirement: "0.9.1", file: "a.bicep", groups: [], source: nil }],
        package_manager: "bicep_artifacts",
        metadata: {
          cli_path: "/cache/bicep-0.50.0",
          entrypoints: %w(infra/app/a.bicep infra/app/b.bicep),
          discovery_groups: [
            { "cli_path" => "/cache/bicep-0.50.0", "entrypoints" => ["infra/app/a.bicep"] },
            { "cli_path" => "/cache/bicep-0.51.0", "entrypoints" => ["infra/app/b.bicep"] }
          ],
          exclude_patterns: ["stale/**"],
          directory: "/infra/app"
        }
      )

      invocations = []
      allow(cli_runner).to receive(:run_update) do |**kwargs|
        invocations << [kwargs[:cli_path], kwargs[:entrypoints], kwargs[:exclude_patterns]]
        target = kwargs[:entrypoints].first
        File.write(
          File.join(kwargs[:working_directory], target),
          "module sa 'br/public:avm/res/storage/storage-account:0.10.0' = {}\n"
        )
        Dependabot::Bicep::CliRunner::UpdateResult.new(
          schema_version: 1,
          updated_files: [target],
          errors: [],
          exit_status: 0
        )
      end

      files = [
        Dependabot::DependencyFile.new(name: "a.bicep", content: "// a\n", directory: "/infra/app"),
        Dependabot::DependencyFile.new(name: "b.bicep", content: "// b\n", directory: "/infra/app")
      ]

      updater = described_class.new(
        dependencies: [split_dep],
        dependency_files: files,
        credentials: [],
        options: { exclude_paths: ["generated/**"] }
      )

      updated = updater.updated_dependency_files
      expect(updated.map(&:name)).to eq(%w(a.bicep b.bicep))
      expect(invocations).to eq(
        [
          ["/cache/bicep-0.50.0", ["infra/app/a.bicep"], ["infra/app/generated/**"]],
          ["/cache/bicep-0.51.0", ["infra/app/b.bicep"], ["infra/app/generated/**"]]
        ]
      )
    end

    it "ignores updated_files paths that escape the workspace root" do
      allow(cli_runner).to receive(:run_update) do |**kwargs|
        File.write(
          File.join(kwargs[:working_directory], "infra/app/main.bicep"),
          "module sa 'br/public:avm/res/storage/storage-account:0.10.0' = {}\n"
        )
        Dependabot::Bicep::CliRunner::UpdateResult.new(
          schema_version: 1,
          updated_files: ["../../etc/passwd", "infra/app/main.bicep"],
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
