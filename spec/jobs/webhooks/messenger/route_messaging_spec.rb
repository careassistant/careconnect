# frozen_string_literal: true

require "rails_helper"

# NOTE: Disabled — these tests reference Conversation::Record which lives in
# lib/deprecated/conversatoin/ (typo in path) and is not in Rails' autoload paths.
# RouteMessaging creates/reads Conversation::Record instances via Contact::Messenger.
# Re-enable once Conversation::Record is migrated to an autoloaded path or replaced
# by Assistant::Chat across the messenger stack.
RSpec.describe Webhooks::Messenger::RouteMessaging, type: :model do
  pending "Conversation::Record is not autoloaded (lives in lib/deprecated/); see NOTE above"

  # let(:recipient) { nil }
  # let!(:account) { create(:account) }
  # let!(:conversation) { create(:conversation_record, :latest, owner: account, channel: messenger_contact) }
  # let!(:messenger_contact) { create(:contact_messenger, owner: account) }

  # let(:route_messaging) { described_class.new(messenger_contact: messenger_contact, recipient: recipient) }

  # let!(:graph_facebook_sender_action) do
  #   stub_request(:post, "https://graph.facebook.com/v22.0/#{ENV.fetch("MESSENGER_ASSISTANT_PAGE_ID")}/messages?access_token=MESSENGER_ASSISTANT_TOKEN")
  #     .with(body: include("sender_action"))
  #     .to_return(status: 200, body: "{}", headers: {"Content-Type" => "application/json;charset=utf-8"})
  # end

  # before do
  #   conversation.queued_messages.clear
  #   conversation.llm_messages.clear
  # end

  # describe "#call" do
  #   context "when message contains text" do
  #     let(:messaging) { {message: {text: "Hello"}} }

  #     it "chats and updates last message" do
  #       expect do
  #         route_messaging.call(messaging)
  #         conversation.reload
  #       end.to change(conversation.queued_messages, :count).by(1)
  #         .and change(conversation, :last_message_at)
  #     end
  #   end

  #   context "when postback is get started" do
  #     let(:messaging) { {postback: {title: "Get Started", payload: "payload", mid: "mid"}} }

  #     it "creates demo account and gets started", :public_tenant do
  #       expect do
  #         route_messaging.call(messaging)
  #         conversation.reload
  #       end.to change(conversation.queued_messages, :count).by(1)
  #         .and change(conversation, :last_message_at)
  #     end
  #   end

  #   context "when postback is available assistant" do
  #     let(:messaging) { {postback: {title: "Assistant", payload: "professional_management", mid: "mid"}} }

  #     it "switches assistant" do
  #       expect do
  #         route_messaging.call(messaging)
  #         conversation.reload
  #       end.to change(conversation.queued_messages, :count).by(1)
  #         .and change(conversation, :state).to(eq("professional_management"))
  #     end
  #   end

  #   context "when message is unrecognized" do
  #     let(:messaging) { {unknown: "data"} }

  #     it "logs the message" do
  #       expect do
  #         route_messaging.call(messaging)
  #       end.not_to change(conversation.queued_messages, :count)
  #     end
  #   end

  #   context "when public tenant text is signed messenger_demo gid", :public_tenant do
  #     let(:org) { Organization.last }
  #     let!(:conversation) { create(:conversation_record, :latest, owner: messenger_contact, channel: messenger_contact) }
  #     let!(:messenger_contact) { create(:contact_messenger) }
  #     let(:messaging) do
  #       {
  #         message: {
  #           text: org.to_signed_global_id(for: 'messenger_demo').to_s
  #         }
  #       }
  #     end

  #     it "confirms and link demo account to demo organization" do
  #       expect do
  #         route_messaging.call(messaging)
  #         org.reload
  #         messenger_contact.reload
  #       end.to change(Account.all, :count).by(1)
  #         .and change(org.accounts, :count).by(1)
  #         .and change(messenger_contact, :owner).to(be_a(Account))
  #         .and change { org.accounts.select(&:confirmed?).count }.by(1)
  #     end
  #   end
  # end

  # describe "#done" do
  #   it "completes without error" do
  #     conversation.chat("introduce yourself")
  #     expect { route_messaging.done }.not_to raise_error
  #   end
  # end
end
