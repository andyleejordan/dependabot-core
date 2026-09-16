# typed: false
# frozen_string_literal: true

require "spec_helper"
require "dependabot/bicep/package_manager"

RSpec.describe Dependabot::Bicep::BicepPackageManager do
  subject(:package_manager) { described_class.new }

  it "reports the pinned parser version using the default support semantics" do
    expect(package_manager.version_to_s).to eq("0.47.16")
    expect(package_manager.deprecated?).to be(false)
    expect(package_manager.unsupported?).to be(false)
  end
end
