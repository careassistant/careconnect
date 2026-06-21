# frozen_string_literal: true

module API
  class SessionsController < API::BaseController
    def summary
      render json: Calendar::Event.summary
    end

    # PATCH /api/sessions/:id
    # Queue actions driven by the operator's gestures. :id is the queue hashid.
    # op: "start" | "cancel" | "transfer". Reuses the Assistant::Tools, then
    # flushes the Broadcaster so the queue refreshes over the chat channel.
    def update
      result = dispatch_op
      if result[:error]
        render_error(result[:error], :unprocessable_entity, details: result.except(:error).presence)
      else
        ::Assistant::Broadcaster.instance.push
        render json: result, status: :ok
      end
    end

    private

    def dispatch_op
      case params[:op]
      when "start"
        ::Assistant::Tools::StartQueuedSession.new.call(
          session_code: params[:id],
          provider_code: params[:provider_code],
          service_codes: Array(params[:service_codes])
        )
      when "cancel"
        ::Assistant::Tools::CancelQueuedCustomer.new.call(
          customer_code: params[:customer_code],
          session_code: params[:id]
        )
      when "transfer"
        ::Assistant::Tools::TransferCustomer.new.call(
          customer_code: params[:customer_code],
          provider_code: params[:provider_code],
          session_code: params[:id]
        )
      when "finish"
        ::Assistant::Tools::FinishSession.new.call(
          session_code: params[:id]
        )
      else
        {error: "unknown_op"}
      end
    end
  end
end
