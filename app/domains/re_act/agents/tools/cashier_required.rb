# frozen_string_literal: true

module ReAct
  module Tools
    # Shared by session-lifecycle tools that move money (StartQueuedSession,
    # FinishSession) — mirrors v2's Assistant::Tools::Base#cashier_required?,
    # ported onto the v3 Domain::Ports::Tool#allowed?(context) hook instead of
    # a bespoke role check, since allowed? is already re-checked at both
    # plan-time (RunAgent) and execution-time (ApplyDecision/RubyLLMToolAdapter).
    module CashierRequired
      def allowed?(context) = Commerce::Cashier.current_for(context.chat.account).present?
    end
  end
end
