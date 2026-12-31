# typed: strict
# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "dependabot/bicep"

RSpec.describe Dependabot::BicepCompiler::FileParser do
  it "reads the checkout directly but edits an inherited pin only in the temporary workspace" do
    Dir.mktmpdir do |repo|
      main = Dependabot::DependencyFile.new(name: "main.bicep", directory: "/build/app", content: "param x string\n")
      FileUtils.mkdir_p(File.join(repo, "build/app"))
      File.write(File.join(repo, main.path), main.decoded_content)
      config = "build/bicepconfig.json"
      original = '{"bicep":{"version":"0.41.2"}}'
      File.write(File.join(repo, config), original)
      status = instance_double(Dependabot::CommandHelpers::ProcessStatus, exitstatus: 0)
      allow(Dependabot::CommandHelpers).to receive(:capture3_with_timeout) do |command, **|
        root = command.last.fetch(:chdir)
        if command.include?("outdated")
          expect(root).to eq(File.realpath(repo))
          [fixture("compiler.json"), "", status, 0.1]
        else
          expect(root).not_to eq(File.realpath(repo))
          path = File.join(root, config)
          File.write(path, File.read(path).sub("0.41.2", "0.50.24"))
          [{ schemaVersion: 1, changedFiles: [config], errors: [] }.to_json, "", status, 0.1]
        end
      end

      pin = described_class.new(dependency_files: [main], source: nil, repo_contents_path: repo).parse.fetch(0)
      checker = Dependabot::Bicep::UpdateChecker.new(dependency: pin, dependency_files: [main], credentials: [])
      updater = Dependabot::Bicep::FileUpdater.new(
        dependencies: checker.updated_dependencies(requirements_to_unlock: :own),
        dependency_files: [main],
        credentials: [],
        repo_contents_path: repo
      )
      edit = updater.updated_dependency_files.fetch(0)
      expect(edit.path).to eq("/build/bicepconfig.json")
      expect(edit.content).to include("0.50.24")
      expect(File.read(File.join(repo, config))).to eq(original)
    end
  end

  it "updates distinct older pins once each without downgrading newer pins" do
    files = [Dependabot::DependencyFile.new(name: "main.bicep", content: "param x string\n")]
    inventory = JSON.parse(fixture("compiler.json"))
    pins = inventory.fetch("dependencies").first.fetch("occurrences")
    { "new" => "0.51.0", "old" => "0.42.0" }.each do |dir, version|
      pins.unshift(
        pins.first.merge(
          "version" => version,
          "reference" => version,
          "location" => { "file" => "#{dir}/bicepconfig.json", "line" => 1, "column" => 21 }
        )
      )
    end
    pins << pins.first
    status = instance_double(Dependabot::CommandHelpers::ProcessStatus, exitstatus: 0)
    from_versions = []
    allow(Dependabot::CommandHelpers).to receive(:capture3_with_timeout) do |command, **|
      if command.include?("outdated")
        [inventory.to_json, "", status, 0.1]
      else
        from = command.fetch(command.index("--from") + 1)
        from_versions << from
        path = pins.find { |pin| pin["version"] == from }.dig("location", "file")
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, '{"bicep":{"version":"0.50.24"}}')
        [{ schemaVersion: 1, changedFiles: [path], errors: [] }.to_json, "", status, 0.1]
      end
    end

    dependencies = described_class.new(dependency_files: files, source: nil).parse
    expect(dependencies.size).to eq(1)
    pin = dependencies.fetch(0)
    expect(pin.version).to eq("0.41.2")
    checker = Dependabot::Bicep::UpdateChecker.new(dependency: pin, dependency_files: files, credentials: [])
    updated = checker.updated_dependencies(requirements_to_unlock: :own)
    expect(updated.fetch(0).requirements.map(&:requirement)).to contain_exactly("0.51.0", "0.50.24", "0.50.24")
    updater = Dependabot::Bicep::FileUpdater.new(dependencies: updated, dependency_files: files, credentials: [])
    expect(updater.updated_dependency_files.map(&:name))
      .to contain_exactly("build/bicepconfig.json", "old/bicepconfig.json")
    expect(from_versions).to contain_exactly("0.41.2", "0.42.0")
  end

  it "keeps inherited exact pins and their release dates but leaves ranges alone" do
    files = %w(infra legacy).map do |directory|
      Dependabot::DependencyFile.new(name: "main.bicep", content: "param x string\n", directory: "/#{directory}")
    end
    status = instance_double(Dependabot::CommandHelpers::ProcessStatus, exitstatus: 0)
    allow(Dependabot::CommandHelpers).to receive(:capture3_with_timeout)
      .and_return([fixture("compiler.json"), "", status, 0.1])
    parser = described_class.new(dependency_files: files, source: nil)

    dependencies = parser.parse
    expect(Dependabot::CommandHelpers).to have_received(:capture3_with_timeout).with(
      array_including("dependency", "outdated", "--kind", "compiler", "infra/*.bicep", "legacy/*.bicepparam"),
      timeout: Dependabot::CommandHelpers::TIMEOUTS::NETWORK
    )
    expect(dependencies.length).to eq(1)
    pin = T.must(dependencies.first)
    expect(pin.package_manager).to eq("bicep_compiler")
    expect(pin.name).to eq("bicep")
    expect(pin.requirements.map(&:file)).to eq(["../build/bicepconfig.json"])

    allow(Time).to receive(:now).and_return(Time.utc(2026, 12, 16))
    checker = Dependabot::Bicep::UpdateChecker.new(
      dependency: pin,
      dependency_files: files,
      credentials: [],
      update_cooldown: Dependabot::Package::ReleaseCooldownOptions.new(default_days: 7)
    )
    expect(checker.latest_version.to_s).to eq("0.41.2")
  end
end
