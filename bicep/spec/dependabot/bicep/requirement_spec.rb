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
  end
end
