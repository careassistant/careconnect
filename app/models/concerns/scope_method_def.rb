# frozen_string_literal: true

module ScopeMethodDef
  extend ActiveSupport::Concern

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

  class_methods do
    def _scope_proxy_names
      @_scope_proxy_names ||= []
    end

    def scope(name, ...)
      _scope_proxy_names << name
      super
    end
  end

  def scope
    ScopeProxy.new(self.class)
  end

end
