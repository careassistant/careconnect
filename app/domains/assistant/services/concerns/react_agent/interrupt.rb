# frozen_string_literal: true

module Assistant
  class ReactAgent
    # Cross-request abort signal — same mechanism as Assistant::Orchestrator's
    # AbortError/force_abort! (see ARCHITECTURE.md "Abort mechanism"), ported
    # so a stale, still-running turn for this chat can be interrupted once a
    # newer message has superseded it. Uses a distinct cache-key scope
    # (`abort: :react_agent`) so it never collides with Orchestrator's own
    # `abort: :orchestrator` signal for the same chat.
    module Interrupt
      extend ActiveSupport::Concern

      AbortError = Class.new(StandardError)

      included do
        option :run_at, default: -> { Time.current.to_f }
      end

      def force_abort!
        Rails.cache.write(abort_cache_key, Time.current.to_f, expires_in: 30.minutes)
      end

      def clear_abort!
        Rails.cache.delete(abort_cache_key)
      end

      # True when an abort was signalled after this turn started (`run_at`).
      def force_abort?
        return false unless Rails.cache.exist?(abort_cache_key)

        abort_at = Rails.cache.read(abort_cache_key)
        run_at <= abort_at
      end

      def raise_abort!
        raise AbortError, "aborted operation #{Time.current.to_f}"
      end

      def transaction(...)
        ActiveRecord::Base.transaction(...)
      end

      private

      def abort_cache_key
        root_chat.to_gid(abort: :react_agent).to_param
      end
    end
  end
end
