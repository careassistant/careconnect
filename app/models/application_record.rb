# frozen_string_literal: true

class ApplicationRecord < ActiveRecord::Base
  include Translation

  primary_abstract_class
  self.implicit_order_column = "created_at"

  ScopeProxy = Struct.new(:klass) do
    private

    def respond_to_missing?(name, ...) = klass._scope_proxy_names.include?(name)

    def method_missing(name, ...)
      unless klass._scope_proxy_names.include?(name)
        raise NoMethodError, "undefined scope '#{name}' for #{klass.name}"
      end

      klass.public_send(name, ...)
    end
  end.freeze

  def scope
    ScopeProxy.new(self.class)
  end

  class << self
    def _scope_proxy_names
      @_scope_proxy_names ||= []
    end

    def scope(name, ...)
      _scope_proxy_names << name
      super
    end

    # WARN: technically events publish happens during the lifecycle of the object model
    def events(publisher)
      define_method(:events) { publisher }
    end

    def sum_money(column: :total_cents)
      Money.from_cents(pick(arel_table[column].sum))
    end
  end
end
