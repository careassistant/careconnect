# frozen_string_literal: true

FactoryBot.define do
  factory :patient_clinical_test, class: "Patient::ClinicalTest" do
    name { "MyString" }
  end
end
