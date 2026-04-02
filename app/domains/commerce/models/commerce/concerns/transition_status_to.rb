# frozen_string_literal: true

module Commerce
  module TransitionStatusTo
    extend ActiveSupport::Concern

    included do
      def transition_to!(new_status)
        update!(status: new_status)
      end

      private

      def status_transition_allowed
        # NOTE: status_was.nil? means this is a new record — allow any initial status assignment.
        return if status_was.nil?

        allowed = self.class.status_transitions.fetch(status_was.to_sym, [])
        return if allowed.include?(status.to_sym)

        errors.add(:status, :invalid_transition, from: status_was, to: status)
      end
    end

    class_methods do
      # NOTE: DSL for declaring allowed state transitions as a hash { from_status => [to_statuses] }.
      # Registers a validation that runs only when status actually changes (not on every save).
      # Terminal states map to empty arrays (e.g. cancelled: [], void: []).
      def transition_status_to(**status_transitions)
        @status_transitions = status_transitions

        validate :status_transition_allowed, if: :status_changed?
      end

      attr_reader :status_transitions
    end
  end
end
