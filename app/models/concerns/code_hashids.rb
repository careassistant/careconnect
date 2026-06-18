# frozen_string_literal: true

module CodeHashids
  CODE_CHARSET = "ABDEFGHJKLMNQRSTUVWXYZ123456789"

  extend ActiveSupport::Concern

  included do
    validates :code, presence: true, uniqueness: true

    attr_readonly :code

    before_validation do
      if new_record? && !code?
        self.code = self.class.compute_code_hashids(self)
      end
    end
  end

  module ClassMethods
    def compute_code_hashids(record)
      field_values = compute_code_hashids_field_values(record)

      suffix = Hashids.new(
        Array(field_values).compact.join(" "),
        3,
        CODE_CHARSET
      ).encode(Time.zone.now.year)
      [code_prefix, suffix].compact.join
    end

    def compute_code_hashids_field_values(record)
      code_hashids_fields.filter_map do |attr|
        next unless record.respond_to?(attr)
        record.send(attr)
      end
    end

    def code_hashids_fields(*fields, prefix: nil)
      @code_prefix = prefix if prefix.present?
      if fields.blank?
        @code_hashids_fields || columns.filter_map { |column| column.name if column.type == :string }
      else
        @code_hashids_fields = fields
      end
    end

    def code_prefix(value = nil)
      if value.blank?
        @code_prefix
      else
        @code_prefix = value
      end
    end
  end
end
