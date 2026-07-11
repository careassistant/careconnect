# frozen_string_literal: true

module ReAct
  module Tools
    class Query
      # Validates raw LLM params against a Registry entry and produces a
      # Validated query value object, or a structured
      # {code: :invalid_query, detail:} error. The only DB access is the
      # resolve_id lookup behind :id filters — agents deal in names and
      # #-codes, never ids, so person references are resolved here and
      # expanded to concrete (type-pinned where polymorphic) conditions.
      # Never raises for bad LLM input — errors become corrective tool
      # observations.
      module Spec
        module_function

        RECORD_CAP = 150

        VALUE_OPS = %w[eq in].freeze
        DATE_OPS  = %w[gt lt gte lte between].freeze
        VALID_OPS = (VALUE_OPS + DATE_OPS).freeze

        Result    = Struct.new(:query, :error)
        Validated = Struct.new(:entry, :filters, :date_range, :limit, keyword_init: true)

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

        def call(entry:, filters: nil, date_range: nil, limit: nil)
          parsed_filters = parse_filters(entry, filters)
          return parsed_filters if parsed_filters.is_a?(Result)

          range = parse_date_range(entry, date_range)
          return range if range.is_a?(Result)

          Result.new(
            Validated.new(entry:, filters: parsed_filters, date_range: range, limit: resolve_limit(limit)),
            nil
          )
        rescue => e
          Rails.logger.warn("[ReAct::Tools::Query::Spec] #{e.class}: #{e.message}")
          fail!(e.message)
        end

        def fail!(detail)
          Result.new(nil, {code: :invalid_query, detail: detail})
        end
        private_class_method :fail!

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
        # (type-pinned where polymorphic) conditions. Date `between` filters
        # get end_of_day normalization here too. Plain filters stay op-based
        # for the Runner.
        def parse_one_filter(fdef, opr, value)
          return parse_between_filter(fdef, opr, value) if fdef[:kind] == :date && opr == "between"
          return parse_virtual_filter(fdef, value) if fdef[:kind] == :virtual
          return {def: fdef, op: opr, value: value} unless fdef[:kind] == :id

          parse_person_filter(fdef, opr, value)
        end
        private_class_method :parse_one_filter

        # `in` takes an array of person refs and unions everyone they resolve
        # to; `eq` stays single-ref. Any unresolvable ref fails the whole
        # filter with its not_found message — a silently dropped person would
        # make the result read as "they have no records".
        def parse_person_filter(fdef, opr, value)
          refs = opr == "in" ? Array(value) : [value]
          ids  = refs.flat_map do |raw|
            ref = raw.to_s.strip.delete_prefix("#")
            return fail!(format(fdef[:not_found], raw)) if ref.blank?

            resolved = fdef[:resolve_id].call(ref)
            return fail!(format(fdef[:not_found], raw)) if resolved.empty?

            resolved
          end
          {conditions: fdef[:conditions].call(ids.uniq)}
        end
        private_class_method :parse_person_filter

        # Virtual filters back computed attributes (no column) — validate the
        # value against the registry's whitelist and hand the Runner the
        # relation-rewriting scope lambda.
        def parse_virtual_filter(fdef, value)
          v = value.to_s.strip
          unless fdef[:values].include?(v)
            return fail!("invalid value #{value.inspect}; allowed: #{fdef[:values].join(", ")}")
          end

          {scope: fdef[:scope], value: v}
        end
        private_class_method :parse_virtual_filter

        # Mirrors parse_explicit_date_range's end_of_day semantics so a
        # between filter's upper bound includes the whole last day instead of
        # Postgres casting it to midnight.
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
          when :virtual then opr == "eq"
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

        def resolve_limit(limit)
          requested = limit.to_i
          return RECORD_CAP if requested <= 0

          [requested, RECORD_CAP].min
        end
        private_class_method :resolve_limit
      end
    end
  end
end
