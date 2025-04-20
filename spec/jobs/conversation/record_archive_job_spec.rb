# frozen_string_literal: true

require "rails_helper"

module Conversation
  RSpec.describe RecordArchiveJob, type: :job do
    let(:fixture_file_path) { "spec/fixtures/models/conversation/llm_message_histories.txt" }

    let(:historical_entries) do
      File.readlines(
        Rails.root.join(fixture_file_path)
      )
    end

    let!(:seed_llm_messages) do
      historical_entries.each_with_index do |json, index|
        message                                    = JSON.parse(json)
        message["at"]                              = (Time.zone.now - index.minute).iso8601
        conversation.llm_messages[message.to_json] = Time.now.utc.to_f
      end
      conversation.llm_message_rehydrate
    end

    let!(:conversation) { create(:conversation_record, :with_account, last_message_at: 4.hours.ago, channel: nil) }

    describe "#perform" do
      it "archives the conversation", queue_adapter: :good_job do
        expect do
          travel_to(15.minutes.ago) { conversation.archive_conversation }
          travel_to(1.day.from_now) { GoodJob.perform_inline }
          conversation.reload
        end.to change(conversation, :status_archived?).to(be_truthy)
          .and change(conversation.threads, :count).to(eq(5))
      end
    end
  end
end
