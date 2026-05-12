# frozen_string_literal: true

require "rails_helper"

RSpec.describe "v2 — walk-in session end-to-end", type: :feature do
  let!(:account)      { create(:account) }
  let(:organization)  { Organization.current }
  let!(:provider)     { create(:provider_profile, name: "John Santos") }
  let!(:service)      { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }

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

  # ChatAskJob uses Assistant::ChatAI.find_or_create_by!(account: account) — a STI
  # subclass of Assistant::Chat. Querying via Assistant::Chat would return a
  # different (type=nil) row.
  def chat
    Assistant::ChatAI.find_or_create_by!(account: account)
  end

  # v1's Assistant::Message::TransientSystemMessage stores assistant-role
  # messages whose content is a JSON envelope ({"transient_system_messages":...}).
  # The v2 Router emits plain text via Broadcaster. Filter to user-facing replies.
  def last_assistant_message
    chat.assistant_messages
        .where(role: "assistant")
        .where.not("content LIKE ?", '{"transient_system_messages%')
        .reorder(created_at: :desc)
        .first
  end

  it "creates a customer, starts session, on confirmation",
     vcr: { cassette_name: "assistant/ai/feature/walk_in_session" } do
    # Sanity-check the v2 flag is actually live before driving the job.
    expect(Organization.current.care_connect_v2?).to eq(true)

    # Turn 1: free-text walk-in request
    perform_message("start a haircut session with Juan Dela Cruz for John")
    expect(last_assistant_message.content).to include("Juan Dela Cruz", "Haircut", "John Santos")
    expect(last_assistant_message.content).to match(/reply yes/i)

    # Turn 2: confirm
    perform_message("yes")
    expect(last_assistant_message.content).to match(/session started/i)

    # Side effects
    customer = Customer::Record.find_by(name: "Juan Dela Cruz") ||
               Customer::Record.where("name ILIKE ?", "%juan%").first
    expect(customer).to be_present
    expect(Calendar::Event.where(customer: customer)).to exist
    expect(Commerce::Order.where(customer: customer)).to exist
  end
end
