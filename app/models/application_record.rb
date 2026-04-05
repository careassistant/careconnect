# frozen_string_literal: true

class ApplicationRecord < ActiveRecord::Base
  include Translation
  include ScopeMethodDef

  primary_abstract_class
  self.implicit_order_column = "created_at"

  delegate :with_advisory_lock, to: :class

  def with_record_lock(&)
    with_advisory_lock("#{Apartment::Tenant.current}/#{self.class.table_name}_#{id}", disable_query_cache: true, &)
  end

  def to_gid(**kwargs)
    kwargs[:tenant] = Apartment::Tenant.current
    super(**kwargs)
  end

  def to_gid_param(**kwargs)
    to_gid(**kwargs).to_param
  end

  class << self
    # WARN: technically events publish happens during the lifecycle of the object model
    def events(publisher)
      define_method(:events) { publisher }
    end

    def sum_money(column: :total_cents)
      Money.from_cents(pick(arel_table[column].sum))
    end
  end
end
