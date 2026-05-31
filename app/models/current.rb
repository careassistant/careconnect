# frozen_string_literal: true

class Current < ActiveSupport::CurrentAttributes
  attribute :account, :organization, :cashier

  def cashier
    attributes[:cashier] ||= account && Commerce::Cashier.current_for(account)
  end
end
