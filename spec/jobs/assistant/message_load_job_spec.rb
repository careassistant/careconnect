# frozen_string_literal: true

require "rails_helper"

module Assistant
  RSpec.describe MessageLoadJob, type: :job do
    let!(:account) { create(:account) }
    let!(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
    let!(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }

    def create_message(content:, role: "assistant")
      chat.assistant_messages.create!(role: role, content: content)
    end

    describe "#perform" do
      context "when the account has messages" do
        before do
          create_message(content: "First reply", role: "assistant")
          create_message(content: "Second reply", role: "assistant")
        end

        it "broadcasts to the account via ChatChannel" do
          expect(ChatChannel).to receive(:broadcast_to).with(account, anything)
          described_class.new.perform(account.id, {})
        end

        it "broadcasts a payload with the load_messages key" do
          broadcast_payload                                                                    = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_account, payload| broadcast_payload = payload }

          described_class.new.perform(account.id, {})

          expect(broadcast_payload).to have_key(:load_messages)
        end

        it "broadcasts the unwrapped reply hashes (id, role, content, text, time)" do
          broadcast_payload                                                                    = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_account, payload| broadcast_payload = payload }

          described_class.new.perform(account.id, {})

          # message_record['reply'] is the inner hash — not wrapped in a 'reply' key
          expect(broadcast_payload[:load_messages]).to all(include("id", "role", "content", "text"))
        end
      end

      context "when the account has more than 10 messages" do
        before do
          12.times { |i| create_message(content: "Reply #{i}", role: "assistant") }
        end

        it "broadcasts only the last 10 messages" do
          broadcast_payload                                                                    = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_account, payload| broadcast_payload = payload }

          described_class.new.perform(account.id, {})

          # Each entry is the message_record['reply'] hash
          expect(broadcast_payload[:load_messages].size).to eq(10)
        end
      end

      context "when the account has no messages" do
        it "broadcasts an empty load_messages list" do
          broadcast_payload                                                                    = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_account, payload| broadcast_payload = payload }

          described_class.new.perform(account.id, {})

          expect(broadcast_payload[:load_messages]).to be_empty
        end
      end

      context "when the account does not exist" do
        it "raises ActiveRecord::RecordNotFound" do
          expect do
            described_class.new.perform(-1, {})
          end.to raise_error(ActiveRecord::RecordNotFound)
        end
      end
    end

    describe "#query_previous_messages" do
      subject(:job) do
        described_class.new.tap do |j|
          j.perform(account.id, {})
        rescue
          nil
        end
      end

      before do
        # Create 12 messages to verify the last(10) limit
        12.times { |i| create_message(content: "Reply #{i}", role: "assistant") }
      end

      it "returns at most 10 messages" do
        job    = described_class.new
        job.instance_variable_set(:@account, account)
        result = job.query_previous_messages({})
        expect(result.size).to eq(10)
      end
    end

    describe "enqueueing" do
      it "can be enqueued with account_id and data" do
        expect do
          described_class.perform_later(account.id, {})
        end.to have_enqueued_job(described_class).with(account.id, {})
      end
    end
  end
end
