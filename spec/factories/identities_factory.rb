# frozen_string_literal: true

FactoryBot.define do
  factory :identity do
    user factory: %i[account]

    trait :webauthn do
      medium { :webauthn }
      identifier { "cred_#{SecureRandom.hex(32)}" }
      public_key { "fake_public_key_#{SecureRandom.hex(8)}" }
      sign_count { 0 }
    end
  end
end
