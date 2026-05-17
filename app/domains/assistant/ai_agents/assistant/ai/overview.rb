# frozen_string_literal: true

require "json"

module Assistant
  module AI
    # Daily operational summary — reads counts and aggregates from the DB
    # and returns a narrative string. Read-only; no SessionStore writes.
    module Overview
      class NarrativeSchema < RubyLLM::Schema
        string :narrative,
          description: "3-5 sentence operational summary written for a busy salon manager. Plain text, no markdown.",
          required: true
      end

      SYSTEM_PROMPT = <<~PROMPT
        You are summarizing a salon's daily operations for a busy manager who is
        glancing at their chat. The user just asked "how's today going?" and you
        receive an exact data snapshot below.

        Write a 3-5 sentence summary that:
          1. States the headline numbers VERBATIM. Do not paraphrase counts.
             "5 new customers" not "a handful". "₱42,500 in orders" not "around
             forty thousand".
          2. Flags anything notable:
             - Wait times over 20 minutes
             - Today's new customers above or below the 7-day average by >50%
             - Empty queue or zero orders today
             - High in_progress order count (>5) suggesting busy floor
          3. Uses an informational tone. No greetings, no closing pleasantries.
             No emoji. No markdown. Plain text only.
          4. Mentions monetary totals in pesos (₱) — convert the cents value
             provided.

        If the data is essentially zero (no waiting, no walk-ins, no orders),
        say so in one sentence.

        Output JSON with a single key "narrative" whose value is the summary.
      PROMPT

      def self.report(chat)
        narrate(collect_data(chat))
      end

      def self.narrate(data)
        chat   = RubyLLM.chat(
          model: "mistral-small-latest",
          provider: :mistral,
          assume_model_exists: true
        )
        chat.add_message(role: :system, content: SYSTEM_PROMPT)
        raw    = chat.with_schema(NarrativeSchema).ask("Data: #{data.to_json}").content
        parsed = raw.is_a?(String) ? JSON.parse(raw) : raw

        parsed["narrative"].presence || data_fallback(data)
      rescue
        data_fallback(data)
      end

      def self.data_fallback(data)
        pesos   = data[:orders][:total_revenue_cents].to_i / 100.0
        longest = data[:waiting][:longest_wait_minutes]

        [
          "Today (#{data[:date]}):",
          "  • Waiting: #{data[:waiting][:count]} (longest #{longest}m)",
          "  • Walk-ins today: #{data[:walk_ins_today]}",
          "  • New customers: #{data[:new_customers][:today]} today vs " \
          "#{data[:new_customers][:last_7_days_avg]}/day last 7 days avg",
          "  • Orders: #{data[:orders][:today_count]} today (₱#{ActiveSupport::NumberHelper.number_to_currency(
            pesos,
            unit: "",
            separator: ".",
            delimiter: ","
          ).strip})"
        ].join("\n")
      end

      def self.collect_data(_chat)
        {
          date: Time.zone.today.iso8601,
          waiting: waiting_block,
          walk_ins_today: walk_ins_block,
          new_customers: new_customers_block,
          orders: orders_block
        }
      end

      def self.waiting_block
        events = Calendar::Event
          .where(status: :upcoming)
          .includes(:customer)
          .order(:created_at)

        customers = events.map do |event|
          waited_seconds = (Time.zone.now - event.created_at).to_i
          {
            code: event.customer_code,
            name: event.customer_full_name,
            waiting_for_minutes: waited_seconds / 60
          }
        end

        longest = customers.pluck(:waiting_for_minutes).max || 0

        {
          count: customers.size,
          longest_wait_minutes: longest,
          customers: customers
        }
      end

      def self.walk_ins_block
        Calendar::Event
          .where(created_at: Time.zone.now.all_day)
          .where(status: %i[in_session occured])
          .count
      end

      def self.new_customers_block
        today_count = Customer::Record
          .where(created_at: Time.zone.now.all_day)
          .count

        last_7d_count = Customer::Record
          .where(
            created_at: 7.days.ago.beginning_of_day..1.day.ago.end_of_day
          )
          .count

        {
          today: today_count,
          last_7_days_avg: (last_7d_count / 7.0).round(1)
        }
      end

      def self.orders_block
        today  = Commerce::Order.where(created_at: Time.zone.now.all_day)
        status = today.group(:status).count
        cents  = today
          .joins(:line_items)
          .sum("commerce_order_items.unit_price_cents * commerce_order_items.unit_qty")

        {
          today_count: today.count,
          by_status: status,
          total_revenue_cents: cents
        }
      end
    end
  end
end
