# frozen_string_literal: true

require "rails_helper"

module Webhooks::Messenger
  describe AssistantController, type: :request do
    before(:each) do
      MessageDeliveriesJob.queued_messages.clear
    end

    describe "POST /webhooks/messenger/assistant", :public_tenant do
      let(:json) do
        File.read("spec/fixtures/webhooks/messenger/assistant.json")
      end

      it "queues MessagingJob and page_inbox message" do |example|
        expect_any_instance_of(MessengerAssistant::FacebookPage).to receive(:valid_hub_signature?).and_return(true)

        expect do
          submit_request(
            example,
            params: json,
            headers: {
              "Content-Type" => "application/json",
              "X-Hub-Signature-256" => "sha256=6d1d79357db9bf37ad390d0fea3b40ef0ae6d3017b8865eabe82ca4006fe229a"
            }
          )
        end.to have_enqueued_job(MessageDeliveriesJob)
          .and change(MessageDeliveriesJob.queued_messages, :count).by(1)
      end
    end
  end
end
