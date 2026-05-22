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
  end
end
