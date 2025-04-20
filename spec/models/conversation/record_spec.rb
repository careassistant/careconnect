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

  describe "#chat!", type: :llm_chat, vcr: {match_requests_on: %i[method uri]} do
    let(:fixture_file_path) { "spec/fixtures/models/conversation/llm_message_histories.txt" }

    let(:historical_entries) do
      File.readlines(
        Rails.root.join(fixture_file_path)
      )
    end

    let!(:seed_llm_messages) do
      historical_entries.each_with_index do |json, index|
        message = JSON.parse(json)
        message['at'] = (Time.zone.now - index.minute).iso8601
        conversation.llm_messages[message.to_json] = Time.now.utc.to_f
      end
      conversation.llm_message_rehydrate
    end

    let(:customer_queue_tool) { conversation.assistant.tools.second }

    it "processes queued messages and prints the last assistant message" do
      # NOTE: since llm message histories already have tool output for
      # available pros, this tool call should not be executed anymore
      expect(customer_queue_tool).not_to receive(:available_idle_pros)
      conversation.chat!("show available pros")
      conversation.assistant.messages
    end
  end

  describe "#commit_llm_messages" do
    let(:fixture_file_path) { "spec/fixtures/models/conversation/llm_message_histories.txt" }

    let(:historical_entries) do
      File.readlines(
        Rails.root.join(fixture_file_path)
      )
    end

    let!(:seed_llm_messages) do
      historical_entries.each do |message|
        conversation.llm_messages[message] = Time.now.utc.to_f
      end
      conversation.llm_message_rehydrate
    end

    it "persist llm messages to threads on status archived" do
      expect do
        conversation.status_archived!
        conversation.reload
      end.to change(conversation.threads, :count).to(eq(conversation.llm_messages.size))
        .and change(conversation, :status_archived?).to(be_truthy)
    end
  end

  describe "#complete!" do
    context "when status is not failure" do
      it "runs the assistant and waits for completion" do
        # Add test logic here
      end
    end

    context "when a Faraday::BadRequestError is raised" do
      it "handles the error and clears llm_messages" do
        # Add test logic here
      end
    end
  end

  describe "#state_change" do
    let(:fixture_file_path) { "spec/fixtures/models/conversation/llm_message_histories.txt" }

    let(:historical_entries) do
      File.readlines(
        Rails.root.join(fixture_file_path)
      )
    end

    let!(:seed_llm_messages) do
      historical_entries.each_with_index do |json, index|
        message = JSON.parse(json)
        message['at'] = (Time.zone.now - index.minute).iso8601
        conversation.llm_messages[message.to_json] = Time.now.utc.to_f
      end
      conversation.llm_message_rehydrate
    end

    it "persist llm messages to threads and clear llm messages" do
      expect do
        conversation.state = "professional_management"
        conversation.save
        conversation.reload
      end.to change(conversation, :threads).to(be_any)
        .and change(conversation, :llm_messages).to(be_empty)
        .and change { conversation.assistant.messages.count }.to(eq(1))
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

  describe '#llm_message_histories' do
    let(:fixture_file_path) { "spec/fixtures/models/conversation/llm_message_histories.txt" }

    let(:historical_entries) do
      File.readlines(
        Rails.root.join(fixture_file_path)
      )
    end

    let!(:seed_llm_messages) do
      historical_entries.each_with_index do |json, index|
        message = JSON.parse(json)
        message['at'] = (Time.zone.now - index.hour).iso8601
        conversation.llm_messages[message.to_json] = Time.zone.now.to_f
      end
      conversation.llm_message_rehydrate
    end

    it "expire messages older than 1 hour" do
      expect(conversation.llm_message_histories.count).to eq(1)
    end
  end
end
