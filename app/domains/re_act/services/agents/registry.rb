# frozen_string_literal: true

module ReAct
  module Agents
    # The Agent Registry (spec §4.5, design §5.2): DSL name → definition
    # class. Serves composition only — sub_agent resolution, slot-3
    # descriptions, ReAct.compose. Persistence recovery stays with
    # Agents::Resolver (chats.agent stores a class name).
    class Registry
      DuplicateName = Class.new(StandardError)

      class << self
        def register(name, klass)
          key      = name.to_s
          existing = catalog[key]
          if existing && existing.name != klass.name
            raise DuplicateName, "agent '#{key}' is already registered to #{existing.name}"
          end

          catalog[key] = klass
        end

        def resolve(name)
          catalog.fetch(name.to_s) { raise KeyError, "no agent registered as '#{name}'" }
        end

        def description_for(name) = resolve(name).config.description

        def names = catalog.keys

        def unregister(name) = catalog.delete(name.to_s)

        def reset! = catalog.clear

        # Boot/CI check (spec §4.5, §11.4): every registered config must construct
        # (this enforces the elicitation prompt), no tool schema may claim the
        # reserved 'context' param, and definition-graph cycles are warned about —
        # Policy#max_depth remains the runtime enforcement.
        def lint!
          catalog.each_value(&:config)
          ensure_no_reserved_params!
          cycle = detect_cycle
          Rails.logger.warn("[ReAct::Agents::Registry] sub_agent cycle: #{cycle.join(" → ")}") if cycle.any?
          cycle
        end

        private

        def catalog = @catalog ||= {}

        # "context" is the adapter-injected keyword (spec §4.7) — a schema claiming
        # it would collide at call time.
        def ensure_no_reserved_params!
          catalog.each do |name, klass|
            klass.config.tools.each do |tool|
              next unless tool.schema.keys.map(&:to_s).include?("context")

              raise ArgumentError,
                "agent '#{name}' tool '#{tool.name}' declares reserved param 'context'"
            end
          end
        end

        def detect_cycle
          catalog.each_key do |name|
            path = find_cycle(name, [])
            return path if path
          end
          []
        end

        def find_cycle(name, path)
          return path + [name] if path.include?(name)

          klass = catalog[name]
          return nil unless klass.respond_to?(:sub_agent_refs)

          klass.sub_agent_refs.each do |ref|
            unless catalog.key?(ref)
              Rails.logger.warn("[ReAct::Agents::Registry] '#{name}' references unregistered agent '#{ref}'")
              next
            end
            found = find_cycle(ref, path + [name])
            return found if found
          end
          nil
        end
      end
    end
  end
end
