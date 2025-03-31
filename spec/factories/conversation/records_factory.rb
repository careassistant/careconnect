# frozen_string_literal: true

FactoryBot.define do
  factory :conversation_record, class: "Conversation::Record" do
    status { 'active' }

    trait :with_account do
      association :owner, factory: :account
    end
  end
end
