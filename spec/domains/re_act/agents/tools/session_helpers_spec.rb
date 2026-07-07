# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::SessionHelpers do
  let(:includer) { Class.new { include ReAct::Tools::SessionHelpers } }
  let(:helper) { includer.new }

  describe "#find_event" do
    let!(:carl) { create(:customer_record) }
    let!(:event) { Calendar::Event.enqueue!(customer: carl, provider: Organization.current) }

    it "finds an event by its hashid" do
      expect(helper.find_event(event.hashid)).to eq(event)
    end

    it "returns nil for an unknown code" do
      expect(helper.find_event("QZZZZZ")).to be_nil
    end
  end
end
