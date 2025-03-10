# frozen_string_literal: true

require "rails_helper"

describe Practitioner::Account, type: :model do
  subject { create(:practitioner_account) }
  it_behaves_like "WorkingHourSchedule"
end
