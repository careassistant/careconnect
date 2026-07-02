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

    xit "enqueues ChatAskJob with the account id and data" do
      data = { "message" => "Hello", "action" => "ask" }
      expect {
        perform(:ask, { "message" => "Hello" })
      }.to have_enqueued_job(Assistant::ChatAskJob).with(account.id, data)
    end

    it "enqueues ReactChatJob with the account id and data" do
      data = { "message" => "Hello", "action" => "ask" }
      expect {
        perform(:ask, { "message" => "Hello" })
      }.to have_enqueued_job(Assistant::ReactChatJob).with(account.id, data)
    end

    it "broadcasts thinking: true to the account stream" do
      expect {
        perform(:ask, { "message" => "Hello" })
      }.to have_broadcasted_to(account).with(a_hash_including("thinking" => true))
    end
  end

  describe "#checkin" do
    before { subscribe }

    it "opens a cashier for the account" do
      expect {
        perform(:checkin, { "opening_cash_cents" => 200_000 })
      }.to change { Commerce::Cashier.open.where(account: account).count }.by(1)
    end

    it "broadcasts the open cashier to the account stream" do
      expect {
        perform(:checkin, { "opening_cash_cents" => 200_000 })
      }.to have_broadcasted_to(account).with(
        a_hash_including("cashier" => a_hash_including("state" => "open"))
      )
    end

    it "broadcasts an error when a cashier is already open" do
      create(:commerce_cashier, account: account)
      expect {
        perform(:checkin, { "opening_cash_cents" => 100 })
      }.to have_broadcasted_to(account).with(a_hash_including("cashier_error"))
    end
  end

  describe "#checkout" do
    before { subscribe }

    it "closes the account's open cashier" do
      cashier = create(:commerce_cashier, account: account)
      perform(:checkout, { "closing_cash_cents" => 0 })
      expect(cashier.reload).to be_closed
    end

    it "broadcasts cashier: nil to the account stream" do
      create(:commerce_cashier, account: account)
      expect {
        perform(:checkout, { "closing_cash_cents" => 0 })
      }.to have_broadcasted_to(account).with(a_hash_including("cashier" => nil))
    end

    it "broadcasts cashier: nil when no cashier is open" do
      expect {
        perform(:checkout, { "closing_cash_cents" => 0 })
      }.to have_broadcasted_to(account).with(a_hash_including("cashier" => nil))
    end
  end
end
