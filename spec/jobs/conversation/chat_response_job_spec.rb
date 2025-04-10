# frozen_string_literal: true

require "rails_helper"

module Conversation
  describe ChatResponseJob, type: :job do
    let!(:conversation) do
      create(
        :conversation_record,
        :with_owner_contact_messenger,
        last_message_at: 4.hours.ago
      ).tap { |c| c.chat("hello") }
    end

    describe "#perform", :public_tenant do
      it "send reply to channel" do
        allow_any_instance_of(Record).to receive(:last_assistant_message).and_return("hello")
        # WARN: stub
        allow_any_instance_of(Record).to receive(:complete!).and_return(true)

        expect_any_instance_of(Contact::Messenger).to receive(:mark_seen)
        expect_any_instance_of(Contact::Messenger).to receive(:typing_on)
        expect_any_instance_of(Contact::Messenger).to receive(:reply)
        described_class.perform_now conversation.id

        # WARN: need to unstub here
        allow_any_instance_of(Record).to receive(:complete!).and_call_original
      end
    end
  end
end
