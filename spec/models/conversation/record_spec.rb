require "rails_helper"

RSpec.describe Conversation::Record, type: :model do
  let!(:conversation) { create(:conversation_record, :with_account, last_message_at: 4.hours.ago, channel: nil) }
  let!(:account) { conversation.owner }
  let!(:org) { account.organizations.first }
  let!(:pros) { create_list(:provider_profile, 2) }

  before do
    conversation.queued_messages.clear
    conversation.llm_messages.clear
  end

  describe "associations" do
    it { should belong_to(:owner) }
    it { should belong_to(:channel).optional }
    it { should belong_to(:recipient).optional }
    it { should have_many(:threads).dependent(:destroy) }
  end

  describe "enums" do
    it { should define_enum_for(:status).with_values(active: 0, archived: 1, failure: 2).with_prefix }
  end

  describe "scopes" do
    describe ".latest" do
      it "returns active records with last_message_at within the last day" do
        expect(described_class.latest.first).to eq(conversation)
      end
    end
  end

  describe "#redis_id_field" do
    it "returns includes the appartment current tenant" do
      expect(conversation.redis_id_field).to include(Apartment::Tenant.current)
    end
  end

  describe "#chat" do
    it "queues messages with the current timestamp" do
      expect do
        conversation.chat("hello")
      end.to change(conversation.queued_messages, :count).by(1)
    end
  end

  describe "#archive_conversation" do
    it "schedules record achive job for tomorrow" do
      expect do
        conversation.archive_conversation
      end.to have_enqueued_job(Conversation::RecordArchiveJob)
    end

    context "with existing scheduled job", queue_adapter: :good_job do
      let(:scheduled_job) { Conversation::RecordArchiveJob.set.scheduled_good_job(conversation.id) }
      before { travel_to 1.hour.ago { conversation.archive_conversation } }

      it "updates the queued scheduled job" do
        expect do
          conversation.archive_conversation
          scheduled_job.reload
        end.to change(scheduled_job, :scheduled_at)
      end
    end
  end
end
