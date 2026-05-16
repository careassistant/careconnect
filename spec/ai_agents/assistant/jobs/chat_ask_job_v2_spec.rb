# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ChatAskJob, "#ask" do
  let!(:account)      { create(:account) }
  let(:organization)  { Organization.current }
  let(:job)           { described_class.new }

  before do
    allow(Account).to receive(:find).with(account.id).and_return(account)
    Current.account      = account
    Current.organization = organization
  end

  after do
    Current.account      = nil
    Current.organization = nil
  end

  it "routes every message through Assistant::AI::Router" do
    router = instance_double(Assistant::AI::Router, route: nil)
    expect(Assistant::AI::Router).to receive(:new).and_return(router)
    expect(router).to receive(:route).with("hello")

    job.send(:ask, "hello")
  end

  it "does not invoke the v1 IntentRouter" do
    router = instance_double(Assistant::AI::Router, route: nil)
    allow(Assistant::AI::Router).to receive(:new).and_return(router)
    expect(Assistant::IntentRouter).not_to receive(:new)

    job.send(:ask, "hello")
  end
end
