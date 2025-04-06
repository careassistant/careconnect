# frozen_string_literal: true

require "rails_helper"

module Webhooks::Messenger
  describe AssistantController, type: :request do
    before(:each) do
      MessengerAssistant::InboxMessageJob.queued_messages.clear
    end

    describe "POST /webhooks/messenger/assistant", :public_tenant do
      let(:json) do
        File.read("spec/fixtures/webhooks/messenger/assistant.json")
      end

      it "queues MessagingJob and page_inbox message" do |example|
        expect do
          submit_request(
            example,
            params: json,
            headers: {"Content-Type" => "application/json"}
          )
        end.to have_enqueued_job(MessengerAssistant::InboxMessageJob)
          .and change(MessengerAssistant::InboxMessageJob.queued_messages, :count).by(1)
      end
    end
  end
end
