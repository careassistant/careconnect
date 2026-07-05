# frozen_string_literal: true

module ReAct
  module Domain
    # The structured result envelope of every run (spec §10):
    # { status:, message:, options:, **data }.
    class AgentResult < Dry::Struct
      RESERVED_KEYS = %i[status message options].freeze

      class Option < Dry::Struct
        attribute :label, Types::NonBlank
        attribute :value, Types::NonBlank
      end

      attribute :status,
        Types::Strict::Symbol.enum(
          :completed,
          :failed,
          :awaiting_confirmation,
          :awaiting_input,
          :paused,
          :halted,
          :closed,
          :running
        )
      attribute :message, Types::Coercible::String
      attribute :options, Types::Array.of(Option).default([].freeze)
      attribute :data, Types::Strict::Hash.default({}.freeze)

      def to_h
        collisions = data.keys.map(&:to_sym) & RESERVED_KEYS
        if collisions.any?
          raise Errors::ReservedKeyCollision, "reserved envelope keys: #{collisions.join(", ")}"
        end

        {status:, message:, options: options.map(&:to_h), **data.transform_keys(&:to_sym)}
      end
    end
  end
end
