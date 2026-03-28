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
        return if status_was.nil?

        allowed = self.class.status_transitions.fetch(status_was.to_sym, [])
        return if allowed.include?(status.to_sym)

        errors.add(:status, :invalid_transition, from: status_was, to: status)
      end
    end

    class_methods do
      def transition_status_to(**status_transitions)
        @status_transitions = status_transitions

        validate :status_transition_allowed, if: :status_changed?
      end

      attr_reader :status_transitions
    end
  end
end
