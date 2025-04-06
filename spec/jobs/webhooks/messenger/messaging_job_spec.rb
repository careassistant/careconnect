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

      context "when messenger has no account" do
        it "responds to messages per conversation", :public_tenant do
          expect do
            subject.perform
          end.to have_enqueued_job(Conversation::ChatResponseJob)
            .and change(Contact::Messenger.all, :size).by(1)
            .and change(Conversation::Record.all, :size).by(1)
        end
      end

      context "when messenger has an existing account" do
        let!(:account) { create(:account) }
        let!(:org) { account.organizations.first }
        let!(:messenger_contact) { create(:contact_messenger, identity: "10154839950642306", owner: account) }

        it "responds to messages per conversation", :public_tenant do
          expect(Conversation::Record).to be_none
          org.switch do
            expect(Conversation::Record).to be_none
          end

          expect do
            subject.perform
          end.to have_enqueued_job(Conversation::ChatResponseJob)

          org.switch do
            expect(Conversation::Record).to be_any
          end
        end
      end
    end
  end
end
