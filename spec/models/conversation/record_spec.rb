require 'rails_helper'

RSpec.describe Conversation::Record, type: :model do
  let!(:conversation) { create(:conversation_record, :with_account, last_message_at: 4.hours.ago) }
  let!(:account) { conversation.owner }
  let!(:org) { account.organizations.first }

  before do
    conversation.queued_messages.clear
    conversation.llm_messages.clear
  end

  describe 'associations' do
    it { should belong_to(:owner) }
    it { should belong_to(:channel).optional }
    it { should belong_to(:recipient).optional }
    it { should have_many(:threads).dependent(:destroy) }
  end

  describe 'enums' do
    it { should define_enum_for(:status).with_values(active: 0, archived: 1, failure: 2).with_prefix }
  end

  describe 'scopes' do
    describe '.latest' do
      it 'returns active records with last_message_at within the last day' do
        expect(described_class.latest.first).to eq(conversation)
      end
    end
  end

  describe '#org_hashid' do
    it 'returns the correct organization hashid' do
      expect(conversation.org_hashid).to include(org.hashid)
    end
  end

  describe '#chat' do
    it 'queues messages with the current timestamp' do
      expect do
        conversation.chat('hello')
      end.to change(conversation.queued_messages, :count).by(1)
    end
  end

  describe '#chat!' do
    let!(:stub_openai_request) do
    end

    it 'processes queued messages and prints the last assistant message' do
      conversation.chat!('hello')
    end
  end

  describe '#complete!' do
    context 'when status is not failure' do
      it 'runs the assistant and waits for completion' do
        # Add test logic here
      end
    end

    context 'when a Faraday::BadRequestError is raised' do
      it 'handles the error and clears llm_messages' do
        # Add test logic here
      end
    end
  end

  describe '#add_message_callback' do
    it 'adds a message to llm_messages with a timestamp' do
      # Add test logic here
    end
  end

  describe '#llm_message_histories' do
    it 'returns the last LLM_MESSAGE_LIMIT messages' do
      # Add test logic here
    end
  end

  describe '#llm_message_rehydrate' do
    it 'rehydrates assistant messages if only one message exists' do
      # Add test logic here
    end
  end
end
