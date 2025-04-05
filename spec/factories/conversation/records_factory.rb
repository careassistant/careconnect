# frozen_string_literal: true

FactoryBot.define do
  factory :conversation_record, class: "Conversation::Record" do
    status { "active" }

    trait :with_account do
      association :owner, factory: :account
    end

    trait :with_owner_contact_messenger do
      association :owner, factory: :contact_messenger
      channel { owner }
    end
  end
end
