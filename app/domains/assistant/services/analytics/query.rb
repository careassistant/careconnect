# frozen_string_literal: true

module Assistant
  module Analytics
    # Executes a validated Spec::Query as a read-only ActiveRecord relation and
    # formats the result. Never persists. Group/aggregate computation is done in
    # SQL; only label resolution and money formatting happen in Ruby.
    module Query
      module_function

      AVG_DURATION_SQL = "EXTRACT(EPOCH FROM (ends_at - starts_at))"

      def call(spec)
        spec.mode == :records ? run_records(spec) : run_aggregate(spec)
      end

      def run_aggregate(spec)
        groups = case spec.group_def&.fetch(:type, nil)
                 when nil then ungrouped(spec)
                 when :column then column_group(spec)
                 when :time then time_group(spec)
                 when :belongs_to then belongs_to_group(spec)
                 when :line_item then line_item_group(spec)
                 end

        {
          metric: spec.metric_alias,
          group_by: spec.group_key,
          groups: finalize(groups, spec),
          recorded_at: Time.current.iso8601
        }
      end
      private_class_method :run_aggregate

      def run_records(spec)
        rel  = base_relation(spec)
        # Deterministic newest-first order so a date-range listing is stable and
        # the RECORD_CAP keeps the most recent rows, not an arbitrary slice.
        rel  = rel.order(spec.config[:date_column] => :desc) if spec.config[:date_column]
        rows = rel.limit(spec.limit + 1).to_a
        {
          records: rows.first(spec.limit).map { |r| spec.config[:projection].call(r) },
          truncated: rows.size > spec.limit,
          recorded_at: Time.current.iso8601
        }
      end
      private_class_method :run_records

      # --- group strategies (return Array<[key, raw_value]>) ---

      def ungrouped(spec)
        [["all", aggregate(base_relation(spec), spec)]]
      end
      private_class_method :ungrouped

      def column_group(spec)
        base_relation(spec).group(Arel.sql(spec.group_def[:sql])).then { |rel| aggregate(rel, spec) }.to_a
      end
      private_class_method :column_group

      def time_group(spec)
        is_hour  = spec.group_def[:unit] == :hour
        local    = local_time_expr(spec.config[:date_column])
        expr     = is_hour ? "EXTRACT(HOUR FROM #{local})" : "DATE(#{local})"
        base_relation(spec).group(Arel.sql(expr)).then { |rel| aggregate(rel, spec) }.map do |k, v|
          [is_hour ? k.to_i.to_s : k.to_s, v]
        end
      end
      private_class_method :time_group

      # Day/hour buckets must use the tenant's local time, not the stored UTC
      # value. `starts_at`/`created_at` are `timestamp without time zone` (UTC);
      # truncating the raw column lands a session just after local midnight on the
      # previous UTC day. Re-interpret as UTC, then convert to the tenant zone.
      def local_time_expr(col)
        tz = ActiveRecord::Base.connection.quote(tenant_time_zone)
        "(#{col} AT TIME ZONE 'UTC' AT TIME ZONE #{tz})"
      end
      private_class_method :local_time_expr

      def tenant_time_zone
        org = Organization.current
        (org.respond_to?(:timezone) && org.timezone.presence) || Time.zone.name
      end
      private_class_method :tenant_time_zone

      def belongs_to_group(spec)
        fk      = spec.group_def[:fk]
        counts  = base_relation(spec).group(fk).then { |rel| aggregate(rel, spec) }
        records = spec.group_def[:resolve].call(counts.keys)
        counts.map { |id, value| [spec.group_def[:label].call(records[id]), value] }
      end
      private_class_method :belongs_to_group

      # Revenue/count of order line items of a given catalog type, scoped to the
      # orders selected by the spec (date_range + filters). Joined via order_id.
      def line_item_group(spec)
        order_ids = base_relation(spec).select(:id)
        items     = Commerce::OrderItem
          .where(order_id: order_ids)
          .where(catalog_item_type: spec.group_def[:item_type])

        grouped = items.group(:catalog_item_id)
        totals  = spec.metric_alias == "revenue" ? grouped.sum(:amount_cents) : grouped.count
        klass   = spec.group_def[:item_type].safe_constantize
        return [] if klass.nil?

        labels  = klass.where(id: totals.keys).index_by(&:id)

        totals.map { |id, value| [labels[id]&.name || "—", value] }
      end
      private_class_method :line_item_group

      # --- shared helpers ---

      def base_relation(spec)
        rel                         = spec.config[:model].all
        if spec.date_range && spec.config[:date_column]
          rel = rel.where(spec.config[:date_column] => spec.date_range)
        end
        spec.filters.each { |f| rel = apply_filter(rel, f) }
        rel
      end
      private_class_method :base_relation

      def apply_filter(rel, filter)
        column = filter[:def][:column]
        case filter[:op]
        when "eq" then rel.where(column => filter[:value])
        when "in" then rel.where(column => Array(filter[:value]))
        when "gt" then rel.where(rel.klass.arel_table[column].gt(filter[:value]))
        when "lt" then rel.where(rel.klass.arel_table[column].lt(filter[:value]))
        when "gte" then rel.where(rel.klass.arel_table[column].gteq(filter[:value]))
        when "lte" then rel.where(rel.klass.arel_table[column].lteq(filter[:value]))
        when "between" then rel.where(column => Range.new(*Array(filter[:value]).first(2)))
        when "not_null"
          filter[:value] == false ? rel.where(column => nil) : rel.where.not(column => nil)
        else rel
        end
      end
      private_class_method :apply_filter

      def aggregate(rel, spec)
        func, column = spec.config[:aggregates].fetch(spec.metric_alias)
        return rel.count if func == :count

        if duration_special_case?(spec, column)
          rel.average(Arel.sql(AVG_DURATION_SQL))
        else
          rel.public_send(func, column)
        end
      end
      private_class_method :aggregate

      def duration_special_case?(spec, column)
        spec.config[:model] == Calendar::Event && column == :duration
      end
      private_class_method :duration_special_case?

      def finalize(groups, spec)
        ordered = case spec.order
                  when :value_desc then groups.sort_by { |_, v| -v.to_f }
                  when :value_asc then groups.sort_by { |_, v| v.to_f }
                  when :key then groups.sort_by { |k, _| k.to_s }
                  else groups
                  end

        money = spec.config[:money].include?(spec.metric_alias)
        curr  = currency
        ordered.first(spec.limit).map do |key, value|
          if money
            money_value = Money.new(value.to_i, curr)
            {key: key.to_s, value: money_value.format, magnitude: money_value.to_f}
          else
            {key: key.to_s, value: value, magnitude: value.to_f}
          end
        end
      end
      private_class_method :finalize

      def currency
        org = Organization.current
        org.respond_to?(:currency) && org.currency.present? ? org.currency : "PHP"
      end
      private_class_method :currency
    end
  end
end
