# typed: strict
# frozen_string_literal: true

require "spec_helper"
require "dependabot/bicep/update_checker"
require_common_spec "update_checkers/shared_examples_for_update_checkers"

RSpec.describe Dependabot::Bicep::UpdateChecker do
  extend T::Sig

  # rubocop:disable RSpec/ScatteredLet -- Keep each signature with its let.
  sig { returns(T::Array[Dependabot::DependencyFile]) }
  let(:dependency_files) do
    [
      Dependabot::DependencyFile.new(
        name: "main.bicep",
        content: "module sa 'br/public:avm/res/storage/storage-account:0.9.1' = {}\n",
        directory: "/"
      )
    ]
  end
  sig { returns(T::Array[T::Hash[String, String]]) }
  let(:available_versions) do
    [
      { "version" => "0.9.1", "published_at" => "2026-01-10T00:00:00Z" },
      { "version" => "0.10.0", "published_at" => "2026-02-01T00:00:00Z" },
      { "version" => "0.11.0-alpha.1", "published_at" => "2026-02-15T00:00:00Z" },
      { "version" => "1.0.0", "published_at" => "2026-03-01T00:00:00Z" }
    ]
  end
  sig { returns(String) }
  let(:package_manager) { "bicep_artifacts" }
  sig { returns(String) }
  let(:dependency_name) { "br:mcr.microsoft.com/bicep/avm/res/storage/storage-account" }
  sig { returns(String) }
  let(:dependency_version) { "0.9.1" }
  sig { returns(Dependabot::Dependency) }
  let(:dependency) do
    Dependabot::Dependency.new(
      name: dependency_name,
      version: dependency_version,
      requirements: [{ requirement: dependency_version, file: "main.bicep", groups: [], source: nil }],
      package_manager: package_manager,
      metadata: { available_versions: available_versions }
    )
  end
  sig { returns(T::Array[String]) }
  let(:ignored_versions) { [] }
  sig { returns(T::Array[Dependabot::SecurityAdvisory]) }
  let(:security_advisories) { [] }
  sig { returns(T.nilable(Dependabot::Package::ReleaseCooldownOptions)) }
  let(:update_cooldown) { nil }
  sig { returns(Dependabot::UpdateCheckers::Base) }
  let(:checker) do
    described_class.new(
      dependency: dependency,
      dependency_files: dependency_files,
      credentials: [],
      ignored_versions: ignored_versions,
      security_advisories: security_advisories,
      update_cooldown: update_cooldown
    )
  end

  # rubocop:enable RSpec/ScatteredLet

  it_behaves_like "an update checker"

  describe "#latest_version" do
    it "returns the highest stable SemVer version" do
      expect(checker.latest_version).to eq(Dependabot::Bicep::Version.new("1.0.0"))
    end

    it "respects ignored_versions" do
      ignored_versions << ">= 1.0.0"
      expect(checker.latest_version).to eq(Dependabot::Bicep::Version.new("0.10.0"))
    end

    it "respects cooldown filtering using publishedAt timestamps" do
      allow(Time).to receive(:now).and_return(Time.utc(2026, 3, 2, 0, 0, 0))
      cooldown = Dependabot::Package::ReleaseCooldownOptions.new(default_days: 7)
      checker_with_cooldown = described_class.new(
        dependency: dependency,
        dependency_files: dependency_files,
        credentials: [],
        update_cooldown: cooldown
      )
      expect(checker_with_cooldown.latest_version).to eq(Dependabot::Bicep::Version.new("0.10.0"))
    end

    context "with bicep_compiler" do
      # rubocop:disable RSpec/ScatteredLet -- Keep each signature with its let.
      sig { returns(String) }
      let(:package_manager) { "bicep_compiler" }
      sig { returns(String) }
      let(:dependency_name) { "bicep" }
      sig { returns(String) }
      let(:dependency_version) { "0.11.0-alpha.1" }
      sig { returns(T::Array[T::Hash[String, String]]) }
      let(:available_versions) do
        [
          { "version" => "0.10.0", "published_at" => "2026-02-01T00:00:00Z" },
          { "version" => "0.11.0-alpha.1", "published_at" => "2026-02-15T00:00:00Z" },
          { "version" => "0.11.0-beta.1", "published_at" => "2026-02-20T00:00:00Z" }
        ]
      end

      # rubocop:enable RSpec/ScatteredLet

      it "always excludes prerelease versions because bicep.version pins reject prereleases" do
        expect(checker.latest_version).to eq(Dependabot::Bicep::Version.new("0.10.0"))
      end
    end
  end

  describe "#lowest_security_fix_version" do
    sig { returns(T::Array[Dependabot::SecurityAdvisory]) }
    let(:security_advisories) do
      [
        Dependabot::SecurityAdvisory.new(
          dependency_name: dependency_name,
          package_manager: package_manager,
          vulnerable_versions: [Dependabot::Bicep::Requirement.new("< 0.10.0")]
        )
      ]
    end

    it "returns the lowest non-vulnerable version instead of the latest" do
      expect(checker.lowest_security_fix_version).to eq(Dependabot::Bicep::Version.new("0.10.0"))
      expect(checker.preferred_resolvable_version).to eq(Dependabot::Bicep::Version.new("0.10.0"))
      expect(checker.updated_requirements).to eq(
        [
          { requirement: "0.10.0", file: "main.bicep", groups: [], source: nil }
        ]
      )
    end
  end

  describe "#can_update?" do
    it "requires unlocking own requirements for an exact pin" do
      expect(checker.can_update?(requirements_to_unlock: :none)).to be(false)
      expect(checker.can_update?(requirements_to_unlock: :own)).to be(true)
    end
  end

  describe "#updated_requirements" do
    sig { returns(Dependabot::Dependency) }
    let(:dependency) do
      Dependabot::Dependency.new(
        name: dependency_name,
        version: dependency_version,
        requirements: [
          { requirement: dependency_version, file: "main.bicep", groups: [], source: { line: 1 } },
          { requirement: dependency_version, file: "modules/storage.bicep", groups: [], source: { line: 4 } }
        ],
        package_manager: package_manager,
        metadata: { available_versions: available_versions }
      )
    end

    it "updates every requirement entry while preserving file and source metadata" do
      expect(checker.updated_requirements).to eq(
        [
          { requirement: "1.0.0", file: "main.bicep", groups: [], source: { line: 1 } },
          { requirement: "1.0.0", file: "modules/storage.bicep", groups: [], source: { line: 4 } }
        ]
      )
    end
  end
end
