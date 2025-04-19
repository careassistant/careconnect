# frozen_string_literal: true

require "rails_helper"

module Conversation
  RSpec.describe RecordArchiveJob, type: :job do
    describe ".reschedule_or_perform_tomorrow" do
      context "when there is a queued job" do
      end

      context "when there is no queued job" do
      end
    end
  end
end
