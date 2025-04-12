# frozen_string_literal: true

FactoryBot.define do
  factory :contact_messenger, class: "Contact::Messenger" do
    identity { Faker::Number.number(digits: 16) }
  end
end
