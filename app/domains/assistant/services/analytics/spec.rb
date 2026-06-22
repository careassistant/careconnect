# frozen_string_literal: true

module Assistant
  module Analytics
    # Validates raw LLM params against the Registry and produces a Query value
    # object, or a structured {code: :invalid_query, detail:} error. No DB access.
    module Spec
      module_function

      RECORD_CAP = 150
      GROUP_CAP  = 100

      VALID_OPS   = %w[eq in gt lt gte lte between not_null].freeze
      DATE_OPS    = %w[gt lt gte lte between].freeze
      PRESENCE_OP = "not_null"

      Result = Struct.new(:query, :error)
      Query  = Struct.new(
        :config,
        :mode,
        :metric_alias,
        :group_key,
        :group_def,
        :filters,
        :date_range,
        :order,
        :limit,
        keyword_init: true
      )

      PRESETS = {
        "today" => -> { Time.zone.now.all_day },
        "yesterday" => -> { 1.day.ago.all_day },
        "this_week" => -> { Time.zone.now.all_week },
        "last_week" => -> { 1.week.ago.all_week },
        "this_month" => -> { Time.zone.now.all_month },
        "last_month" => -> { 1.month.ago.all_month },
        "last_7_days" => -> { 7.days.ago.beginning_of_day..Time.zone.now.end_of_day },
        "last_30_days" => -> { 30.days.ago.beginning_of_day..Time.zone.now.end_of_day }
      }.freeze

      # rubocop:disable Metrics/ParameterLists, Layout/LineLength
      def call(model:, mode: "aggregate", metric: nil, group_by: nil, filters: nil, date_range: nil, order: nil, limit: nil)
        config = Registry.fetch(model)
        return fail!("unknown model #{model.inspect}") if config.nil?

        mode_sym       = mode.to_s == "records" ? :records : :aggregate
        metric_alias   = resolve_metric(config, metric, mode_sym)
        return metric_alias if metric_alias.is_a?(Result)

        group          = resolve_group(config, group_by)
        return group if group.is_a?(Result)

        parsed_filters = parse_filters(config, filters)
        return parsed_filters if parsed_filters.is_a?(Result)

        range          = parse_date_range(config, date_range)
        return range if range.is_a?(Result)

        success(config, mode_sym, metric_alias, group, parsed_filters, range, order, limit)
      rescue => e
        fail!(e.message)
      end
      # rubocop:enable Metrics/ParameterLists, Layout/LineLength

      def fail!(detail)
        Result.new(nil, {code: :invalid_query, detail: detail})
      end
      private_class_method :fail!

      def success(config, mode_sym, metric_alias, group, parsed_filters, range, order, limit) # rubocop:disable Metrics/ParameterLists
        Result.new(
          Query.new(
            config: config,
            mode: mode_sym,
            metric_alias: metric_alias,
            group_key: group&.first,
            group_def: group&.last,
            filters: parsed_filters,
            date_range: range,
            order: resolve_order(order),
            limit: resolve_limit(mode_sym, limit)
          ),
          nil
        )
      end
      private_class_method :success

      def resolve_metric(config, metric, mode_sym)
        return nil if mode_sym == :records
        return "count" if metric.blank?

        alias_name = metric.to_s.split(":").first
        return fail!("unknown metric #{metric.inspect}") unless config[:aggregates].key?(alias_name)

        alias_name
      end
      private_class_method :resolve_metric

      def resolve_group(config, group_by)
        return nil if group_by.blank?

        gdef = config[:groups][group_by.to_s]
        return fail!("unknown group_by #{group_by.inspect}") if gdef.nil?

        if gdef[:type] == :time && config[:date_column].nil?
          return fail!("group_by #{group_by.inspect} needs a date column")
        end

        [group_by.to_s, gdef]
      end
      private_class_method :resolve_group

      def parse_filters(config, filters)
        return [] if filters.blank?

        raw = filters.is_a?(String) ? JSON.parse(filters) : filters
        parse_filter_array(config, Array(raw))
      rescue JSON::ParserError => e
        fail!("filters not valid JSON: #{e.message}")
      end
      private_class_method :parse_filters

      def parse_filter_array(config, raw)
        raw.map do |f|
          key  = (f["col"] || f[:col]).to_s
          fdef = config[:filters][key]
          return fail!("unknown filter column #{key.inspect}") if fdef.nil?

          op = (f["op"] || f[:op] || "eq").to_s
          return fail!("invalid operator #{op.inspect}") unless VALID_OPS.include?(op)
          return fail!("operator #{op} not allowed on #{key}") unless op_allowed?(fdef[:kind], op)

          {def: fdef, op: op, value: f["value"] || f[:value]}
        end
      end
      private_class_method :parse_filter_array

      def op_allowed?(kind, opr)
        case kind
        when :presence then opr == PRESENCE_OP
        when :date then DATE_OPS.include?(opr)
        else %w[eq in].include?(opr)
        end
      end
      private_class_method :op_allowed?

      def parse_date_range(config, date_range)
        return nil if date_range.blank?
        return fail!("date_range not supported for this model") if config[:date_column].nil?

        preset = PRESETS[date_range.to_s]
        return preset.call if preset

        parse_explicit_date_range(date_range)
      end
      private_class_method :parse_date_range

      def parse_explicit_date_range(date_range)
        parsed = date_range.is_a?(String) ? JSON.parse(date_range) : date_range
        from   = Time.zone.parse((parsed["from"] || parsed[:from]).to_s).beginning_of_day
        to     = Time.zone.parse((parsed["to"] || parsed[:to]).to_s).end_of_day
        from..to
      rescue JSON::ParserError, TypeError, ArgumentError
        fail!("date_range #{date_range.inspect} is not a known preset or {from,to}")
      end
      private_class_method :parse_explicit_date_range

      def resolve_order(order)
        case order.to_s
        when "value desc", "value_desc" then :value_desc
        when "value asc", "value_asc" then :value_asc
        when "" then nil
        else :key
        end
      end
      private_class_method :resolve_order

      def resolve_limit(mode_sym, limit)
        cap       = mode_sym == :records ? RECORD_CAP : GROUP_CAP
        requested = limit.to_i
        return cap if requested <= 0

        [requested, cap].min
      end
      private_class_method :resolve_limit
    end
  end
end
