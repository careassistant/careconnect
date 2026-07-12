# frozen_string_literal: true

module ReAct
  module Tools
    class Analyze
      # Validates raw LLM params against a Registry entry and produces a
      # Validated query value object, or a structured {code: :invalid_query,
      # detail:} error. Person filters resolve here (name-or-#-code → pinned
      # polymorphic conditions) — the only DB access. Never raises for bad
      # LLM input — errors become corrective tool observations.
      module Spec
        module_function

        GROUP_CAP = 100

        VALUE_OPS = %w[eq in].freeze
        DATE_OPS  = %w[gt lt gte lte between].freeze
        VALID_OPS = (VALUE_OPS + DATE_OPS).freeze

        # Line-item groups aggregate order line items, not orders — only
        # count and revenue have meaningful line-item semantics.
        LINE_ITEM_METRICS = %w[count revenue].freeze

        # Aliased from the records twin — date presets must never drift
        # between the two tools.
        PRESETS = Query::Spec::PRESETS

        Result    = Struct.new(:query, :error)
        Validated = Struct.new(
          :entry,
          :metric,
          :group_key,
          :group_def,
          :filters,
          :date_range,
          :order,
          :limit,
          keyword_init: true
        )

        # rubocop:disable Metrics/ParameterLists
        def call(entry:, metric: nil, group_by: nil, filters: nil, date_range: nil, order: nil, limit: nil)
          resolved_metric = resolve_metric(entry, metric)
          return resolved_metric if resolved_metric.is_a?(Result)

          group = resolve_group(entry, group_by)
          return group if group.is_a?(Result)

          compat = validate_metric_group(resolved_metric, group)
          return compat if compat.is_a?(Result)

          parsed_filters = parse_filters(entry, filters)
          return parsed_filters if parsed_filters.is_a?(Result)

          range = parse_date_range(entry, date_range)
          return range if range.is_a?(Result)

          success(entry, resolved_metric, group, parsed_filters, range, order, limit)
        rescue => e
          Rails.logger.warn("[ReAct::Tools::Analyze::Spec] #{e.class}: #{e.message}")
          fail!(e.message)
        end
        # rubocop:enable Metrics/ParameterLists

        def fail!(detail)
          Result.new(nil, {code: :invalid_query, detail: detail})
        end
        private_class_method :fail!

        # rubocop:disable Metrics/ParameterLists
        def success(entry, metric, group, parsed_filters, range, order, limit)
          Result.new(
            Validated.new(
              entry:,
              metric:,
              group_key: group&.first,
              group_def: group&.last,
              filters: parsed_filters,
              date_range: range,
              order: resolve_order(order),
              limit: resolve_limit(limit)
            ),
            nil
          )
        end
        # rubocop:enable Metrics/ParameterLists
        private_class_method :success

        def resolve_metric(entry, metric)
          return "count" if metric.blank?

          alias_name = metric.to_s.split(":").first
          unless entry[:aggregates].key?(alias_name)
            return fail!("unknown metric #{metric.inspect}; available: #{entry[:aggregates].keys.join(", ")}")
          end

          alias_name
        end
        private_class_method :resolve_metric

        def resolve_group(entry, group_by)
          return nil if group_by.blank?

          gdef = entry[:groups][group_by.to_s]
          if gdef.nil?
            return fail!("unknown group_by #{group_by.inspect}; available: #{entry[:groups].keys.join(", ")}")
          end

          [group_by.to_s, gdef]
        end
        private_class_method :resolve_group

        def validate_metric_group(metric, group)
          return nil unless group&.last&.fetch(:type, nil) == :line_item
          return nil if LINE_ITEM_METRICS.include?(metric)

          fail!("metric #{metric.inspect} cannot group by #{group.first.inspect}; use count or revenue")
        end
        private_class_method :validate_metric_group

        def parse_filters(entry, filters)
          return [] if filters.blank?

          raw = filters.is_a?(String) ? JSON.parse(filters) : filters
          raw = [raw] if raw.is_a?(Hash)
          return fail!("filters must be a JSON array of {col,op,value} objects") unless valid_filter_shape?(raw)

          parse_filter_array(entry, raw)
        rescue JSON::ParserError => e
          fail!("filters not valid JSON: #{e.message}")
        end
        private_class_method :parse_filters

        def valid_filter_shape?(raw)
          raw.is_a?(Array) && raw.all?(Hash)
        end
        private_class_method :valid_filter_shape?

        def parse_filter_array(entry, raw)
          raw.map do |f|
            key  = (f["col"] || f[:col]).to_s
            fdef = entry[:filters][key]
            return fail!("unknown filter column #{key.inspect}") if fdef.nil?

            op = (f["op"] || f[:op] || "eq").to_s
            return fail!("invalid operator #{op.inspect}") unless VALID_OPS.include?(op)
            return fail!("operator #{op} not allowed on #{key}") unless op_allowed?(fdef[:kind], op)

            parsed = parse_one_filter(fdef, op, f["value"] || f[:value])
            return parsed if parsed.is_a?(Result)

            parsed
          end
        end
        private_class_method :parse_filter_array

        # Person filters resolve here: name-or-#-code → ids → concrete
        # type-pinned conditions. Date `between` filters get end_of_day
        # normalization. Plain filters stay op-based for the Runner.
        def parse_one_filter(fdef, opr, value)
          return parse_between_filter(fdef, opr, value) if fdef[:kind] == :date && opr == "between"
          return {def: fdef, op: opr, value: value} unless fdef[:kind] == :id

          ref = value.to_s.strip.delete_prefix("#")
          return fail!(format(fdef[:not_found], value)) if ref.blank?

          ids = fdef[:resolve_id].call(ref)
          return fail!(format(fdef[:not_found], value)) if ids.empty?

          {conditions: fdef[:conditions].call(ids)}
        end
        private_class_method :parse_one_filter

        # Mirrors parse_explicit_date_range's end_of_day semantics so a
        # between filter's upper bound includes the whole last day.
        def parse_between_filter(fdef, opr, value)
          from_raw, to_raw = Array(value).first(2)
          return fail!("between needs [from, to]") if to_raw.nil?

          from = Time.zone.parse(from_raw.to_s)&.beginning_of_day
          to   = Time.zone.parse(to_raw.to_s)&.end_of_day
          return fail!("between needs [from, to]") if from.nil? || to.nil?

          {def: fdef, op: opr, value: [from, to]}
        rescue ArgumentError
          fail!("between needs [from, to]")
        end
        private_class_method :parse_between_filter

        def op_allowed?(kind, opr)
          case kind
          when :date then DATE_OPS.include?(opr)
          when :id then opr == "eq"
          else VALUE_OPS.include?(opr)
          end
        end
        private_class_method :op_allowed?

        def parse_date_range(entry, date_range)
          return nil if date_range.blank?
          return fail!("date_range not supported for this model") if entry[:date_column].nil?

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
        rescue JSON::ParserError, TypeError, ArgumentError, NoMethodError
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

        def resolve_limit(limit)
          requested = limit.to_i
          return GROUP_CAP if requested <= 0

          [requested, GROUP_CAP].min
        end
        private_class_method :resolve_limit
      end
    end
  end
end
