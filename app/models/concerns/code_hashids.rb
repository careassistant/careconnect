# frozen_string_literal: true

module CodeHashids
  CODE_CHARSET = "ABDEFGHJKLMNQRSTUVWXYZ123456789"

  extend ActiveSupport::Concern

  included do
    validates :code, presence: true, uniqueness: true

    attr_readonly :code

    before_validation do
      if new_record? && !code?
        field_values = self.class.code_hashids_fields.filter_map do |attr|
          next unless respond_to?(attr)

          send(attr)
        end

        prefix = self.class.code_prefix
        suffix = Hashids.new(
          field_values.compact.join(" "),
          3,
          CODE_CHARSET
        ).encode(Time.zone.now.year)

        self.code = [prefix, suffix].compact.join
      end
    end
  end

  module ClassMethods
    def code_hashids_fields(*fields, prefix: nil)
      @code_prefix = prefix if prefix.present?
      if fields.blank?
        @code_hashids_fields || columns.filter_map { |column| column.name if column.type == :string }
      else
        @code_hashids_fields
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
