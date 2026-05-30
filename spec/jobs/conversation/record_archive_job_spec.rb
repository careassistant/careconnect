# frozen_string_literal: true

require "rails_helper"

module Conversation
  RSpec.xdescribe RecordArchiveJob, type: :job do
    let!(:conversation) { create(:conversation_record, :with_account, last_message_at: 4.hours.ago, channel: nil) }

    describe "#perform" do
      it "archives the conversation", queue_adapter: :good_job do
        expect do
          travel_to(15.minutes.ago) { conversation.archive_conversation }
          travel_to(1.day.from_now) { GoodJob.perform_inline }
          conversation.reload
        end.to change(conversation, :status_archived?).to(be_truthy)
      end
    end
  end
end
