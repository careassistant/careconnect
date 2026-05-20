# frozen_string_literal: true

FactoryBot.define do
  factory :assistant_chat, class: "Assistant::Chat" do
    account
    assistant_ai_model do
      Assistant::AIModel.find_or_create_by!(model_id: "deepseek-v4-pro") do |m|
        m.provider = "deepseek"
        m.name     = "DeepSeek v4 Pro"
      end
    end
  end
end
