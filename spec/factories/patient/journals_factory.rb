# frozen_string_literal: true

FactoryBot.define do
  factory :patient_journal, class: "Patient::Journal" do
    entry { "MyText" }
  end
end
