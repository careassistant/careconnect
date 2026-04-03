# frozen_string_literal: true

module Commerce
  module ChatAgent::Tools
    class Queue < Base
      description "Queue a #{Customer.t(:term)} to a specific #{Provider.t(:term)} or to any available #{Provider.t(:term)}. " \
                  "If no #{Provider.t(:code)} is provided, assigns to any available #{Provider.t(:term)}."

      param :customer_code, desc: "#{Customer.t(:code)} of the #{Customer.t(:term)} to queue", required: true
      param :pro_code, desc: "#{Provider.t(:code)} of the target #{Provider.t(:term)} (omit to assign to any available)", required: false

      def execute(customer_code:, pro_code: nil)
      rescue ActiveRecord::RecordNotFound
        "Failure: #{Customer.t(:code)} #{customer_code} does not exists"
      rescue => e
        { tool: self.name, error: e.message }
      end
    end
  end
end
