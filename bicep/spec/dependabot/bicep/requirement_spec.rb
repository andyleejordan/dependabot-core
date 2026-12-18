# typed: strict
# frozen_string_literal: true

require "spec_helper"
require "dependabot/bicep/requirement"

RSpec.describe Dependabot::Bicep::Requirement do
  describe ".requirements_array" do
    it "parses comma-separated requirements" do
      reqs = described_class.requirements_array(">= 1.0.0, < 2.0.0")
      expect(reqs.length).to eq(1)
      expect(reqs.first).to be_satisfied_by(Dependabot::Bicep::Version.new("1.5.0"))
      expect(reqs.first).not_to be_satisfied_by(Dependabot::Bicep::Version.new("2.0.0"))
    end

    it "preserves SemVer prerelease ordering and build metadata in requirement bounds" do
      prerelease_req = described_class.new(">= 1.0.0-rc.2")
      expect(prerelease_req).to be_satisfied_by(Dependabot::Bicep::Version.new("1.0.0-rc.3"))
      expect(prerelease_req).not_to be_satisfied_by(Dependabot::Bicep::Version.new("1.0.0-rc.1"))

      exact_prerelease = described_class.new("= 1.2.3-rc.1")
      expect(exact_prerelease).to be_satisfied_by(Dependabot::Bicep::Version.new("1.2.3-rc.1"))

      build_req = described_class.new("= 1.2.3+build.1")
      expect(build_req).to be_satisfied_by(Dependabot::Bicep::Version.new("1.2.3+build.2"))
    end
  end
end
