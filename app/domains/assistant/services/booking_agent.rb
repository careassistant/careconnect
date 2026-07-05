# frozen_string_literal: true

module Assistant
  # Recursive agent delegate (see docs/assistant/react-agent-feature.md §11.3)
  # scheduling/listing/cancelling/rescheduling a customer's future
  # appointment — registered under `ask_booking` in ReactAgent::DELEGATES.
  # A leaf specialist: DELEGATES is empty, so it never recurses further.
  class BookingAgent < ReactAgent
    TOOLBOX   = {
      book_appointment: Tools::BookAppointment,
      list_available_slots: Tools::ListAvailableSlots,
      list_bookings: Tools::ListBookings,
      cancel_booking: Tools::CancelBooking,
      reschedule_booking: Tools::RescheduleBooking
    }.freeze
    DELEGATES = {}.freeze

    DESCRIPTION = <<~DESC
      Delegate to the booking specialist to schedule, view, cancel, or
      reschedule a customer's future appointment (not today's walk-in queue —
      that stays on your own queue_customer/start_queued_session tools).
      Arguments: query: string — the booking request, in natural language.
    DESC

    ELICITATION = <<~ELICIT
      Example — delegating a future appointment request (free-text query, not structured args):
      Request: book Bob with Alice next Tuesday at 2pm
      {"thought": "A future date, not today's queue — delegate to booking.", "action": "ask_booking", "action_input": {"query": "Book Bob with Alice next Tuesday at 2pm"}, "answer": ""}
      Observation: {"message": "Booked — Bob with Alice, Tue Jul 14, 2:00 PM (Q8PZ8).", "status": "done"}
      {"thought": "Booking confirmed.", "action": "final_answer", "action_input": "", "answer": "Booked Bob with Alice for Tue Jul 14 at 2:00 PM (Q8PZ8)."}
    ELICIT

    class << self
      def toolbox = TOOLBOX
      def delegates = DELEGATES
      def step_agent = StepAgent
      def elicitation = ELICITATION
    end
  end
end
