# frozen_string_literal: true

module Assistant
  module ToolRegistry
    module_function

    CATEGORY_TOOLS = {
      customer_ops: %i[find_customer create_customer update_customer],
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
        start_queued_session
        finish_session
        add_item_to_order
        count_walk_ins_today
        count_new_customers_today
        orders_summary_today
      ],
      report: %i[
        list_queue
        count_walk_ins_today
        count_new_customers_today
        orders_summary_today
      ],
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
      start_queued_session: Tools::StartQueuedSession,
      finish_session: Tools::FinishSession,
      add_item_to_order: Tools::AddItemToOrder,
      count_walk_ins_today: Tools::CountWalkInsToday,
      count_new_customers_today: Tools::CountNewCustomersToday,
      orders_summary_today: Tools::OrdersSummaryToday
    }.freeze

    def for(category:, gate:)
      names   = CATEGORY_TOOLS.fetch(category, [])
      classes = names.map { |n| TOOL_CLASSES.fetch(n) }
      gate == :open ? classes : classes.select(&:read?)
    end

    def tool_catalogs
      tools.map do |name, type, desc|
        "  #{name.ljust(30)} — #{type.ljust(5)} — #{desc}"
      end.join("\n")
    end

    def tools
      TOOL_CLASSES
        .map { |sym, klass| [sym.to_s, klass.read? ? "read" : "write", klass.description.to_s] }
        # reads first, then writes — matches the existing prompt convention
        .sort_by! { |name, type, _desc| [type == "write" ? 1 : 0, name] }
    end
  end
end
