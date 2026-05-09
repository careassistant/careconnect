# frozen_string_literal: true

module Assistant
  module AI
    # Fixed-reply module returned by Router when the LLM classifier
    # reports :out_of_scope (delete, export, payment capture, etc.).
    # Future: classify which kind. v1 returns default.
    module OutOfScope
      REPLIES = {
        delete:  "I can't delete records — please use the admin interface.",
        export:  "I can't export data — please use the export tools.",
        payment: "I can only issue invoices, not capture payments.",
        default: "That's not something I can help with right now."
      }.freeze

      def self.respond(_user_message)
        REPLIES.fetch(:default)
      end
    end
  end
end
