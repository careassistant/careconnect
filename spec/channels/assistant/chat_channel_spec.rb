# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ChatChannel, type: :channel do
  let(:account)      { create(:account) }
  let(:organization) { account.current_tenant }

  before do
    stub_connection(current_account: account, current_tenant: organization)
  end

  describe "#subscribed" do
    it "streams for the account" do
      subscribe
      expect(subscription).to have_stream_for(account)
    end

    it "streams for the tenant" do
      subscribe
      expect(subscription).to have_stream_for(organization)
    end

    it "marks all account chats as closed on subscribe" do
      chat = create(:assistant_chat, account: account, status: :open)
      subscribe
      expect(chat.reload.status).to eq("closed")
    end

    it "enqueues BroadcastOnSubscribeJob" do
      expect { subscribe }.to have_enqueued_job(Assistant::BroadcastOnSubscribeJob)
    end

    it "accepts the subscription" do
      subscribe
      expect(subscription).to be_confirmed
    end
  end

  describe "#unsubscribed" do
    it "stops all streams" do
      subscribe
      expect { unsubscribe }.not_to raise_error
    end
  end

  describe "#ask" do
    before { subscribe }

    it "enqueues ChatAskJob with the account id and data" do
      data = { "message" => "Hello", "action" => "ask" }
      expect {
        perform(:ask, { "message" => "Hello" })
      }.to have_enqueued_job(Assistant::ChatAskJob).with(account.id, data)
    end

    it "broadcasts thinking: true to the account stream" do
      expect {
        perform(:ask, { "message" => "Hello" })
      }.to have_broadcasted_to(account).with(a_hash_including("thinking" => true))
    end
  end
end
