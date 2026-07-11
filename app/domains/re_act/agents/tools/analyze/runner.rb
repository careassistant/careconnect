# frozen_string_literal: true

module ReAct
  module Tools
    class Analyze
      # Executes a Spec::Validated aggregation as read-only SQL and returns
      # {metric:, group_key:, groups:, truncated:, recorded_at:} for the shell
      # to render. Group/aggregate computation happens in SQL; only label
      # resolution and money formatting happen in Ruby. Never persists. The
      # registry entry's :scope is applied first when declared.
      module Runner
        module_function

        def call(validated)
          groups = case validated.group_def&.fetch(:type, nil)
                   when nil then [["all", aggregate(base_relation(validated), validated)]]
                   when :column then column_group(validated)
                   when :time then time_group(validated)
                   when :belongs_to then belongs_to_group(validated)
                   when :line_item then line_item_group(validated)
                   end

          finalize(groups, validated)
        end

        # --- group strategies (return Array<[key, raw_value]>) ---

        def column_group(validated)
          rel = base_relation(validated).group(Arel.sql(validated.group_def[:sql]))
          aggregate(rel, validated).to_a
        end
        private_class_method :column_group

        # Day/hour buckets must use the tenant's local time, not the stored
        # UTC value — truncating the raw column lands an event just after
        # local midnight on the previous UTC day. Re-interpret as UTC, then
        # convert to the tenant zone.
        def time_group(validated)
          is_hour = validated.group_def[:unit] == :hour
          local   = local_time_expr(validated.entry[:date_column])
          expr    = is_hour ? "EXTRACT(HOUR FROM #{local})" : "DATE(#{local})"
          aggregate(base_relation(validated).group(Arel.sql(expr)), validated).map do |k, v|
            [is_hour ? k.to_i.to_s : k.to_s, v]
          end
        end
        private_class_method :time_group

        def local_time_expr(column)
          tz = ActiveRecord::Base.connection.quote(tenant_time_zone)
          "(#{column} AT TIME ZONE 'UTC' AT TIME ZONE #{tz})"
        end
        private_class_method :local_time_expr

        def tenant_time_zone
          Organization.current.timezone.presence || Time.zone.name
        end
        private_class_method :tenant_time_zone

        def belongs_to_group(validated)
          gdef    = validated.group_def
          rel     = base_relation(validated)
          rel     = rel.where(gdef[:pin]) if gdef[:pin]
          totals  = aggregate(rel.group(gdef[:fk]), validated)
          records = gdef[:resolve].call(totals.keys)
          totals.map { |id, value| [gdef[:label].call(records[id]), value] }
        end
        private_class_method :belongs_to_group

        # Revenue/count of the selected orders' line items of a catalog type,
        # scoped to the orders the spec selects (scope + date_range + filters).
        def line_item_group(validated)
          gdef  = validated.group_def
          items = Commerce::OrderItem
            .where(order_id: base_relation(validated).select(:id))
            .where(catalog_item_type: gdef[:item_type])
            .group(:catalog_item_id)

          totals = validated.metric == "revenue" ? items.sum(:amount_cents) : items.count
          klass  = gdef[:item_type].safe_constantize
          return [] if klass.nil?

          labels = klass.where(id: totals.keys).index_by(&:id)
          totals.map { |id, value| [labels[id]&.name || "—", value] }
        end
        private_class_method :line_item_group

        # --- shared helpers ---

        def base_relation(validated)
          entry = validated.entry
          rel   = entry[:model].all
          rel   = entry[:scope].call(rel) if entry[:scope]
          rel   = rel.where(entry[:date_column] => validated.date_range) if validated.date_range

          validated.filters.each { |f| rel = apply_filter(rel, f) }
          rel
        end
        private_class_method :base_relation

        def apply_filter(rel, filter)
          # Person filters arrive pre-resolved by Spec as concrete conditions.
          return rel.where(filter[:conditions]) if filter[:conditions]

          column = filter[:def][:column]
          arel   = rel.klass.arel_table[column]
          case filter[:op]
          when "eq" then rel.where(column => filter[:value])
          when "in" then rel.where(column => Array(filter[:value]))
          when "gt" then rel.where(arel.gt(filter[:value]))
          when "lt" then rel.where(arel.lt(filter[:value]))
          when "gte" then rel.where(arel.gteq(filter[:value]))
          when "lte" then rel.where(arel.lteq(filter[:value]))
          when "between" then rel.where(column => Range.new(*Array(filter[:value]).first(2)))
          end
        end
        private_class_method :apply_filter

        # A String column is a SQL expression (e.g. avg_duration) — wrap it.
        def aggregate(rel, validated)
          func, column = validated.entry[:aggregates].fetch(validated.metric)
          return rel.count if func == :count

          column = Arel.sql(column) if column.is_a?(String)
          rel.public_send(func, column)
        end
        private_class_method :aggregate

        # Sort on raw values BEFORE money formatting, then cap and format.
        def finalize(groups, validated)
          ordered = case validated.order
                    when :value_desc then groups.sort_by { |_, v| -v.to_f }
                    when :value_asc then groups.sort_by { |_, v| v.to_f }
                    when :key then groups.sort_by { |k, _| k.to_s }
                    else groups
                    end

          money      = validated.entry[:money].include?(validated.metric)
          curr       = currency
          limited    = ordered.first(validated.limit)
          rows       = limited.map { |key, value| [key.to_s, money ? Money.new(value.to_i, curr).format : value] }
          # Same currency-aware conversion .format uses (Money#to_f divides by
          # the currency's actual subunit_to_unit, not a hardcoded 100) — a
          # chart's numeric magnitude for a money metric must be in major
          # units to match its own formatted display value, not raw cents.
          raw_values = limited.map { |key, value| [key.to_s, money ? Money.new(value.to_i, curr).to_f : value.to_f] }

          {
            metric: validated.metric,
            group_key: validated.group_key,
            groups: rows,
            raw_values: raw_values,
            truncated: ordered.size > validated.limit,
            recorded_at: Time.current.iso8601
          }
        end
        private_class_method :finalize

        def currency
          Organization.current.currency.presence || "PHP"
        end
        private_class_method :currency
      end
    end
  end
end
