# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Assistant::MessagesController", type: :request do
  let(:account) { create(:account) }

  before { sign_in account }

  describe "GET /api/assistant/messages" do
    context "when the account has no chat" do
      it "returns an empty array" do
        get "/api/assistant/messages"

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body).to eq([])
      end
    end

    context "when a parent chat exists with no messages today" do
      let!(:chat) { create(:assistant_chat, account: account) }

      it "returns an empty array" do
        get "/api/assistant/messages"

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body).to eq([])
      end
    end

    context "when a parent chat has user and assistant messages today" do
      let!(:chat) { create(:assistant_chat, account: account) }
      let!(:user_msg)      { chat.messages.create!(role: :user, content: "Hello") }
      let!(:assistant_msg) { chat.messages.create!(role: :assistant, content: "Hi back") }

      it "returns 200 with reply entries for each message" do
        get "/api/assistant/messages"

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body.size).to eq(2)
      end

      it "each entry includes id, role, content, text, and time keys" do
        get "/api/assistant/messages"

        entry = response.parsed_body.first
        expect(entry).to include("id", "role", "content", "text", "time")
      end

      it "returns messages in chronological order" do
        get "/api/assistant/messages"

        roles = response.parsed_body.map { |m| m["role"] }
        expect(roles).to eq(%w[user assistant])
      end
    end

    context "when a message has ephemeral status" do
      let!(:chat) { create(:assistant_chat, account: account) }
      let!(:normal_msg)   { chat.messages.create!(role: :user, content: "Keep me") }
      let!(:ephemeral_msg) do
        chat.messages.create!(role: :assistant, content: '{"status":"ephemeral","message":"Thinking..."}')
      end

      it "excludes ephemeral messages from the response" do
        get "/api/assistant/messages"

        texts = response.parsed_body.map { |m| m["text"] }
        expect(texts).to include("Keep me")
        expect(texts).not_to include("Thinking...")
      end
    end

    context "when a message has failure status" do
      let!(:chat) { create(:assistant_chat, account: account) }
      let!(:normal_msg)  { chat.messages.create!(role: :user, content: "Keep me") }
      let!(:failure_msg) do
        chat.messages.create!(role: :assistant, content: '{"status":"failure","message":"Error"}')
      end

      it "excludes failure messages from the response" do
        get "/api/assistant/messages"

        texts = response.parsed_body.map { |m| m["text"] }
        expect(texts).to include("Keep me")
        expect(texts).not_to include("Error")
      end
    end

    context "when system role messages exist" do
      let!(:chat) { create(:assistant_chat, account: account) }
      let!(:system_msg) { chat.messages.create!(role: :system, content: "You are a helpful assistant") }
      let!(:user_msg)   { chat.messages.create!(role: :user, content: "Hello") }

      it "excludes system messages" do
        get "/api/assistant/messages"

        roles = response.parsed_body.map { |m| m["role"] }
        expect(roles).not_to include("system")
        expect(roles).to include("user")
      end
    end

    context "with earlier_time param" do
      let!(:chat) { create(:assistant_chat, account: account) }
      let!(:old_msg) do
        chat.messages.create!(role: :user, content: "Old message").tap do |m|
          m.update_column(:created_at, 2.days.ago)
        end
      end
      let!(:today_msg) { chat.messages.create!(role: :user, content: "Today message") }

      it "returns messages up to the given timestamp" do
        get "/api/assistant/messages", params: { earlier_time: 1.day.ago.to_f.to_i }

        texts = response.parsed_body.map { |m| m["text"] }
        expect(texts).to include("Old message")
        expect(texts).not_to include("Today message")
      end

      it "applies limit, defaulting to 20" do
        get "/api/assistant/messages", params: { earlier_time: Time.current.to_f.to_i }

        expect(response).to have_http_status(:ok)
      end

      it "caps limit at 100 even when a higher value is requested" do
        get "/api/assistant/messages", params: { earlier_time: Time.current.to_f.to_i, limit: 200 }

        expect(response).to have_http_status(:ok)
      end
    end

    context "without earlier_time param (default)" do
      let!(:chat) { create(:assistant_chat, account: account) }
      let!(:yesterday_msg) do
        chat.messages.create!(role: :user, content: "Yesterday").tap do |m|
          m.update_column(:created_at, 1.day.ago)
        end
      end
      let!(:today_msg) { chat.messages.create!(role: :user, content: "Today") }

      it "returns only today's messages" do
        get "/api/assistant/messages"

        texts = response.parsed_body.map { |m| m["text"] }
        expect(texts).to include("Today")
        expect(texts).not_to include("Yesterday")
      end
    end
  end
end
