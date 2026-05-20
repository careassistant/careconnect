# frozen_string_literal: true

require "rails_helper"

RSpec.describe "v3 Orchestrator end-to-end flows", :mistral, :deepseek do
  let(:chat) { create(:assistant_chat) }

  describe "Walk-in session end-to-end" do
    # IDs are pinned so the recorded cassette's start_walk_in_session args
    # (which echo back the find_* tool results) match on replay.
    let!(:john) { create(:customer_record, id: 815, name: "John Smith") }
    let!(:alice) { create(:provider_profile, id: 463, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, name: "Haircut", code: "HAIRCUT") }

    it "starts a walk-in session in two turns",
      vcr: {
        cassette_name: "features/assistant/v3_walk_in",
        # Tool results echo back generated codes/IDs; match on method+uri to keep replay stable.
        match_requests_on: %i[method uri]
      } do
      Assistant::Orchestrator.call(chat: chat, message: "walk-in John with Alice for haircut")
      expect(chat.reload.assistant_messages.where(role: "assistant").last.content).to match(/confirm/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true

      expect do
        Assistant::Orchestrator.call(chat: chat, message: "yes")
      end.to change(Calendar::Event, :count).by(1)
        .and change(Commerce::Order, :count).by(1)

      expect(Calendar::Event.order(:created_at).last.status.to_s).to eq("in_session")
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end
end
