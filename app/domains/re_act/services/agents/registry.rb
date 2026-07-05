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

        private

        def catalog = @catalog ||= {}
      end
    end
  end
end
