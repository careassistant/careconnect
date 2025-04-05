# frozen_string_literal: true

require "rails_helper"

module Webhooks::Messenger
  describe MessagingJob, type: :job do
    describe "#perform" do
      let(:json) do
        File.read("spec/fixtures/webhooks/messenger/assistant.json")
      end

      before do
        described_class.queued_messages.clear
        described_class.page_inbox(JSON.parse(json))
      end

      it "responds to messages per conversation" do
        expect do
          subject.perform
        end.to have_enqueued_job(Conversation::ChatResponseJob)
      end
    end
  end
end
