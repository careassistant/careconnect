# frozen_string_literal: true

require "rails_helper"

RSpec.describe "v2 — multi-intent end-to-end", type: :feature do
  let!(:account) { create(:account) }
  let(:organization) { Organization.current }
  let!(:provider) { create(:provider_profile, name: "John Santos") }
  let!(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
  let!(:juan)     { create(:customer_record, name: "Juan Dela Cruz") }
  let!(:maria)    { create(:customer_record, name: "Maria Santos") }

  before do
    organization.update!(care_connect_v2_enabled: true)
    Current.account      = account
    Current.organization = organization
  end

  after do
    Current.account      = nil
    Current.organization = nil
  end

  def perform_message(message)
    Assistant::ChatAskJob.new.perform(account.id, "message" => message)
  end

  def chat
    Assistant::ChatAI.find_or_create_by!(account: account)
  end

  # v1's transient_system_messages emit assistant-role JSON envelopes.
  # Filter to plain text replies.
  def last_assistant_message
    chat.assistant_messages
        .where(role: "assistant")
        .where.not("content LIKE ?", '{"transient_system_messages%')
        .reorder(created_at: :desc)
        .first
  end

  it "queues Juan and starts Maria's session on a single confirmation",
     vcr: { cassette_name: "assistant/ai/feature/multi_intent" } do
    expect(Organization.current.care_connect_v2?).to eq(true)

    # Turn 1: multi-intent free-text request
    perform_message("queue Juan with John and start a haircut session with Maria Santos for John")
    reply = last_assistant_message.content
    expect(reply).to match(/queue.+customer|walk.in.session|task/i)
    expect(reply).to match(/reply yes/i)

    # Turn 2: confirm all
    perform_message("yes")
    reply = last_assistant_message.content
    expect(reply).to match(/completed/i)

    # Side effects: queue entry + walk-in event + order
    expect(Calendar::Event.where(customer: juan, status: :upcoming)).to exist
    expect(Calendar::Event.where(customer: maria, status: :in_session)).to exist
    expect(Commerce::Order.where(customer: maria)).to exist
  end
end
