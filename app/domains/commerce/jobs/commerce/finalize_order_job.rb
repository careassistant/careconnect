# frozen_string_literal: true

module Commerce
  class FinalizeOrderJob < ApplicationJob
    def perform(order_id:, cashier_id: nil)
      order = Commerce::Order.find(order_id)
      ApplicationRecord.transaction do
        order.update!(cashier_id: cashier_id) if cashier_id
        order.transition_to!(:completed)
      end
    end
  end
end
