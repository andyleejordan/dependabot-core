# typed: false
# frozen_string_literal: true

require "spec_helper"
require "dependabot/bicep/version"

RSpec.describe Dependabot::Bicep::Version do
  describe ".correct?" do
    it "accepts strict SemVer versions, prereleases, and build metadata" do
      expect(described_class.correct?("0.9.1")).to be(true)
      expect(described_class.correct?("1.2.3-alpha.1")).to be(true)
      expect(described_class.correct?("1.2.3+build.45")).to be(true)
      expect(described_class.correct?("1.2.3-rc.1+sha.abc")).to be(true)
    end

    it "rejects nil, empty, non-SemVer, and malformed strings" do
      expect(described_class.correct?(nil)).to be(false)
      expect(described_class.correct?("")).to be(false)
      expect(described_class.correct?("latest")).to be(false)
      expect(described_class.correct?("1.2")).to be(false)
      expect(described_class.correct?("01.2.3")).to be(false)
      expect(described_class.correct?("v1.0.0")).to be(false)
      expect(described_class.correct?("1.2.3+bad+meta")).to be(false)
    end
  end

  describe "#<=> and #prerelease?" do
    it "compares SemVer versions and orders prereleases below stable" do
      expect(described_class.new("0.10.0")).to be > described_class.new("0.9.9")
      expect(described_class.new("1.0.0")).to be > described_class.new("1.0.0-rc.1")
      expect(described_class.new("1.0.0-alpha.1")).to be_prerelease
      expect(described_class.new("1.0.0")).not_to be_prerelease
    end

    it "orders SemVer 2.0 prerelease identifiers numerically and below non-numeric identifiers" do
      expect(described_class.new("1.0.0-1")).to be < described_class.new("1.0.0-alpha")
      expect(described_class.new("1.0.0-alpha.2")).to be < described_class.new("1.0.0-alpha.10")
      expect(described_class.new("1.0.0-alpha")).to be < described_class.new("1.0.0-alpha.1")
    end

    it "preserves original string in #to_s while ignoring build metadata in comparisons" do
      v1 = described_class.new("1.2.3+build.1")
      v2 = described_class.new("1.2.3+build.2")
      expect(v1.to_s).to eq("1.2.3+build.1")
      expect(v1).to eq(v2)
    end
  end
end
