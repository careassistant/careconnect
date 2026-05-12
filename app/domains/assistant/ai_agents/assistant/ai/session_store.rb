# frozen_string_literal: true

module Assistant
  module AI
    # Single point of read/write for the ai_session JSONB on Assistant::Chat.
    # All keys round-trip as symbols on read; persisted as strings (JSONB).
    module SessionStore
      PAIRED_KEYS = {
        active_agent: :agent_state,
        active_plan:  nil
      }.freeze

      def self.load(chat)
        (chat.ai_session || {}).deep_symbolize_keys
      end

      def self.save(chat, **attrs)
        merged = (chat.ai_session || {}).merge(attrs.deep_stringify_keys)
        chat.update!(ai_session: merged)
      end

      def self.clear!(chat, key)
        key      = key.to_sym
        paired   = PAIRED_KEYS[key]
        stripped = (chat.ai_session || {}).except(key.to_s, paired&.to_s)
        chat.update!(ai_session: stripped)
      end
    end
  end
end
