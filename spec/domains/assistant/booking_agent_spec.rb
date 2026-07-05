# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::BookingAgent do
  let(:chat) { create(:assistant_chat) }

  def call_agent(message)
    described_class.new(chat: chat).call(message: message)
    chat.reload.messages.where(role: "assistant").last.content
  end

  def step_response(action, input)
    instance_double(
      "RubyLLM::Message",
      content: {"thought" => "next", "action" => action, "action_input" => input.to_json, "answer" => ""}
    )
  end

  def final_answer_response(text)
    instance_double(
      "RubyLLM::Message",
      content: {"thought" => "", "action" => "final_answer", "action_input" => "", "answer" => text}
    )
  end

  def stub_asks(*responses)
    queue = responses.flatten
    allow_any_instance_of(Assistant::Chat).to receive(:ask) { queue.shift }
  end

  describe "class configuration" do
    it "scopes its own toolbox to the 5 booking tools" do
      expect(described_class.toolbox.keys).to contain_exactly(
        :book_appointment, :list_available_slots, :list_bookings, :cancel_booking, :reschedule_booking
      )
    end

    it "has no further delegates (a leaf specialist)" do
      expect(described_class.delegates).to eq({})
    end

    it "derives its own action list" do
      expect(described_class.actions).to eq(
        %w[book_appointment list_available_slots list_bookings cancel_booking reschedule_booking final_answer]
      )
    end
  end

  describe "the ReAct loop with real tools" do
    let!(:carl) { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1)
    end

    it "books an appointment end to end" do
      starts_at = monday.in_time_zone.change(hour: 10)
      stub_asks(
        step_response("book_appointment", {customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601}),
        final_answer_response("Booked it.")
      )

      reply = JSON.parse(call_agent("book Carl with Alice next Monday at 10am"))

      expect(reply).to eq("status" => "done", "message" => "Booked it.")
      expect(Calendar::Event.where(customer: carl, owner: alice)).to be_present
    end

    it "retries with a different time after a slot-conflict observation" do
      starts_at = monday.in_time_zone.change(hour: 10)
      Calendar::Event.book!(customer: create(:customer_record), provider: alice, starts_at: starts_at)

      prompts = []
      queue   = [
        step_response("book_appointment", {customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601}),
        step_response("book_appointment", {customer_code: carl.code, provider_code: alice.code, starts_at: (starts_at + 1.hour).iso8601}),
        final_answer_response("Booked at 11am instead.")
      ]
      allow_any_instance_of(Assistant::Chat).to receive(:ask) do |_instance, prompt|
        prompts << prompt
        queue.shift
      end

      reply = JSON.parse(call_agent("book Carl with Alice next Monday at 10am"))

      expect(reply).to eq("status" => "done", "message" => "Booked at 11am instead.")
      expect(prompts.last).to include("Observation:")
      expect(Calendar::Event.where(customer: carl, owner: alice)).to be_present
    end

    it "lists a customer's bookings" do
      booking = Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
      stub_asks(
        step_response("list_bookings", {customer_code: carl.code}),
        final_answer_response("You have one booking with Alice.")
      )

      reply = JSON.parse(call_agent("what bookings does Carl have?"))

      expect(reply).to eq("status" => "done", "message" => "You have one booking with Alice.")
      expect(booking.reload).to be_status_tentative
    end

    it "cancels a booking after staff confirms" do
      booking = Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
      stub_asks(
        step_response("cancel_booking", {booking_code: booking.hashid}),
        final_answer_response("Cancelled.")
      )

      reply1 = JSON.parse(call_agent("cancel Carl's booking #{booking.hashid}"))
      expect(reply1["status"]).to eq("confirmation")
      expect(booking.reload).to be_status_tentative

      reply2 = JSON.parse(call_agent("yes"))
      expect(reply2).to eq("status" => "done", "message" => "Cancelled.")
      expect(booking.reload).to be_status_cancelled
    end

    it "does not cancel when staff declines" do
      booking = Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
      # A decline is resolved deterministically by Confirmation#resolve_pending
      # (never LLM-narrated) — it short-circuits with the shared
      # ReactAgent::NEGATIVE_REPLY constant, so only the gating step_response
      # is ever consumed.
      stub_asks(step_response("cancel_booking", {booking_code: booking.hashid}))

      call_agent("cancel Carl's booking #{booking.hashid}")
      reply = JSON.parse(call_agent("no"))

      expect(reply).to eq("status" => "abort", "message" => Assistant::ReactAgent::NEGATIVE_REPLY)
      expect(booking.reload).to be_status_tentative
    end

    it "reschedules a booking after staff confirms" do
      booking  = Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
      new_time = monday.in_time_zone.change(hour: 14)
      stub_asks(
        step_response("reschedule_booking", {booking_code: booking.hashid, starts_at: new_time.iso8601}),
        final_answer_response("Rescheduled.")
      )

      call_agent("move Carl's booking #{booking.hashid} to 2pm")
      reply = JSON.parse(call_agent("yes"))

      expect(reply).to eq("status" => "done", "message" => "Rescheduled.")
      expect(booking.reload.starts_at).to eq(new_time)
    end
  end
end
