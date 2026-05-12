# frozen_string_literal: true

require "rails_helper"

module Assistant
  RSpec.describe ChatAskJob, "#ask v2 flag", type: :job do
    let!(:account)     { create(:account) }
    let(:organization) { Organization.current }
    let(:job)          { described_class.new }

    before do
      Current.account      = account
      Current.organization = organization
      # Prevent idle_chat? from triggering a reset — not the concern of these specs.
      allow_any_instance_of(Assistant::Chat).to receive(:idle_chat?).and_return(false)
    end

    after do
      Current.account      = nil
      Current.organization = nil
    end

    context "when the org has v2 enabled" do
      before { organization.update!(care_connect_v2_enabled: true) }

      it "routes to Assistant::AI::Router#route" do
        router = instance_double(Assistant::AI::Router, route: nil)
        expect(Assistant::AI::Router).to receive(:new).and_return(router)
        expect(router).to receive(:route).with("hello v2")

        job.send(:ask, "hello v2")
      end

      it "does not invoke the v1 IntentRouter" do
        router = instance_double(Assistant::AI::Router, route: nil)
        allow(Assistant::AI::Router).to receive(:new).and_return(router)
        expect(Assistant::IntentRouter).not_to receive(:new)

        job.send(:ask, "hello v2")
      end
    end

    context "when the org has v2 disabled" do
      before { organization.update!(care_connect_v2_enabled: false) }

      it "uses the v1 IntentRouter path and does not touch Assistant::AI::Router" do
        expect(Assistant::AI::Router).not_to receive(:new)

        router_double = instance_double(Assistant::IntentRouter, routed?: false)
        allow(Assistant::IntentRouter).to receive(:new).and_return(router_double)
        allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return("v1 reply")

        job.send(:ask, "hello v1")
      end
    end
  end
end
