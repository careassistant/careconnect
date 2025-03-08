# frozen_string_literal: true

FactoryBot.define do
  factory :patient_record, class: "Patient::Record" do
    name { "MyString" }
  end
end
