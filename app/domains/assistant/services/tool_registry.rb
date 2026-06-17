# frozen_string_literal: true

module Assistant
  module ToolRegistry
    module_function

    CATEGORY_TOOLS = {
      customer_ops: %i[find_customer create_customer update_customer cancel_queued_customer transfer_customer],
      session_ops: %i[
        find_customer
        create_customer
        find_provider
        find_service
        find_product
        list_queue
        list_available_providers
        find_active_session
        queue_customer
        cancel_queued_customer
        transfer_customer
        start_queued_session
        finish_session
        add_item_to_order
      ],
      multi: %i[
        find_customer
        create_customer
        update_customer
        find_provider
        find_service
        find_product
        list_queue
        list_available_providers
        find_active_session
        queue_customer
        cancel_queued_customer
        transfer_customer
        start_queued_session
        finish_session
        add_item_to_order
        count_walk_ins_today
        count_new_customers_today
        orders_summary_today
        mark_provider_late
        mark_provider_unavailable
      ],
      report: %i[
        list_queue
        count_walk_ins_today
        count_new_customers_today
        orders_summary_today
      ],
      attendance_ops: %i[find_provider mark_provider_late mark_provider_unavailable],
      out_of_scope: []
    }.freeze

    TOOL_CLASSES = {
      find_customer: Tools::FindCustomer,
      create_customer: Tools::CreateCustomer,
      update_customer: Tools::UpdateCustomer,
      find_provider: Tools::FindProvider,
      find_service: Tools::FindService,
      find_product: Tools::FindProduct,
      list_queue: Tools::ListQueue,
      list_available_providers: Tools::ListAvailableProviders,
      find_active_session: Tools::FindActiveSession,
      queue_customer: Tools::QueueCustomer,
      cancel_queued_customer: Tools::CancelQueuedCustomer,
      transfer_customer: Tools::TransferCustomer,
      start_queued_session: Tools::StartQueuedSession,
      finish_session: Tools::FinishSession,
      add_item_to_order: Tools::AddItemToOrder,
      count_walk_ins_today: Tools::CountWalkInsToday,
      count_new_customers_today: Tools::CountNewCustomersToday,
      orders_summary_today: Tools::OrdersSummaryToday,
      mark_provider_late: Tools::MarkProviderLate,
      mark_provider_unavailable: Tools::MarkProviderUnavailable
    }.freeze

    def for(category:, gate:)
      names   = CATEGORY_TOOLS.fetch(category, [])
      classes = names.map { |n| TOOL_CLASSES.fetch(n) }
      gate == :open ? classes : classes.select(&:read?)
    end

    def tool_catalogs
      tools.map do |name, type, cashier, desc|
        "  #{name.ljust(30)} — #{type.ljust(5)} — cashier:#{cashier.ljust(3)} — #{desc}"
      end.join("\n")
    end

    def tools
      rows = TOOL_CLASSES.map do |sym, klass|
        type    = if klass.read?
                    "read"
                  elsif klass.trusted?
                    "auto"
                  else
                    "write"
                  end
        cashier = klass.cashier_required? ? "yes" : "no"
        [sym.to_s, type, cashier, klass.description.to_s]
      end
      rows.sort_by! { |_name, type, _cashier, _desc| %w[read auto write].index(type) }
    end
  end
end
