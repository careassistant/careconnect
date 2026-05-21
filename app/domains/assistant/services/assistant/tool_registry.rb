# frozen_string_literal: true

module Assistant
  module ToolRegistry
    module_function

    CATEGORY_TOOLS = {
      customer_ops: %i[find_customer create_customer update_customer],
      session_ops: %i[
        find_customer
        find_provider
        find_service
        list_queue
        list_available_providers
        find_active_session
        queue_customer
        start_queued_session
        finish_session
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
      find_customer: Assistant::Tools::FindCustomer,
      create_customer: Assistant::Tools::CreateCustomer,
      update_customer: Assistant::Tools::UpdateCustomer,
      find_provider: Assistant::Tools::FindProvider,
      find_service: Assistant::Tools::FindService,
      list_queue: Assistant::Tools::ListQueue,
      list_available_providers: Assistant::Tools::ListAvailableProviders,
      find_active_session: Assistant::Tools::FindActiveSession,
      queue_customer: Assistant::Tools::QueueCustomer,
      start_queued_session: Assistant::Tools::StartQueuedSession,
      finish_session: Assistant::Tools::FinishSession,
      count_walk_ins_today: Assistant::Tools::CountWalkInsToday,
      count_new_customers_today: Assistant::Tools::CountNewCustomersToday,
      orders_summary_today: Assistant::Tools::OrdersSummaryToday
    }.freeze

    def for(category:, gate:)
      names   = CATEGORY_TOOLS.fetch(category, [])
      classes = names.map { |n| TOOL_CLASSES.fetch(n) }
      gate == :open ? classes : classes.select(&:read?)
    end
  end
end
