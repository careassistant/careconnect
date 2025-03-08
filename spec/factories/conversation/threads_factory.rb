# frozen_string_literal: true

FactoryBot.define do
  factory :conversation_thread, class: "Conversation::Thread" do
    conversation { nil }
  end
end
