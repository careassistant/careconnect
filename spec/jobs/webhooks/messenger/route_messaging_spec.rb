require "rails_helper"

RSpec.describe Webhooks::Messenger::RouteMessaging, type: :model do
  let(:messenger_contact) { double("MessengerContact") }
  let(:recipient) { double("Recipient") }
  let(:conversation) { double("Conversation", chat: nil, update_last_message_at: nil, update: nil, queued_messages: []) }
  let(:route_messaging) { described_class.new(messenger_contact: messenger_contact, recipient: recipient) }

  before do
    allow(messenger_contact).to receive(:conversations).and_return(double(find_or_create_latest: conversation))
  end

  describe "#call" do
    context "when message contains text" do
      let(:messaging) { {message: {text: "Hello"}} }

      it "chats and updates last message" do
        expect(conversation).to receive(:chat).with("Hello")
        expect(conversation).to receive(:update_last_message_at)
        route_messaging.call(messaging)
      end
    end

    context "when postback is get started" do
      let(:messaging) { {postback: {title: "Get Started", payload: "payload"}} }

      it "creates demo account and gets started" do
        expect(route_messaging).to receive(:create_demo_account)
        expect(route_messaging).to receive(:get_started).with("payload")
        route_messaging.call(messaging)
      end
    end

    context "when postback is available assistant" do
      let(:messaging) { {postback: {title: "Assistant", payload: "assistant"}} }

      before do
        allow(route_messaging).to receive(:available_assistant?).and_return(true)
      end

      it "switches assistant" do
        expect(route_messaging).to receive(:switch_assistant).with("assistant")
        route_messaging.call(messaging)
      end
    end

    context "when message is unrecognized" do
      let(:messaging) { {unknown: "data"} }

      it "logs the message" do
        expect(Rails.logger).to receive(:debug).with(messaging)
        route_messaging.call(messaging)
      end
    end
  end

  describe "#available_assistant?" do
    it "checks if assistant is available" do
      allow(Organization.current).to receive(:available_assistants).and_return(["assistant"])
      expect(route_messaging.available_assistant?("assistant")).to be true
    end
  end

  describe "#get_started?" do
    it 'returns true for "Get Started"' do
      expect(route_messaging.get_started?("Get Started")).to be true
    end
  end

  describe "#create_demo_account" do
    it "creates a demo account and replies with confirmation token" do
      account = double("Account", confirmation_token: "token")
      allow(Account).to receive(:find_or_create_by!).and_return(account)
      expect(messenger_contact).to receive(:reply).with("Your demo account confirmation token *token*", by: conversation)
      route_messaging.create_demo_account
    end
  end

  describe "#done" do
    it "performs chat response job if there are queued messages" do
      allow(conversation).to receive(:queued_messages).and_return([double])
      expect(Conversation::ChatResponseJob).to receive(:perform_later).with(conversation.id)
      route_messaging.done
    end
  end
end
