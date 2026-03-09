# frozen_string_literal: true

module ToStringAttributes
  extend ActiveSupport::Concern

  SKIP_TYPE = [:vector, :uuid, :tsvector].freeze

  # rubocop:disable Metrics/BlockLength
  included do
    # This method will convert the record to a string representation
    def to_s(*attrs, values_only: false)
      if attrs.empty?
        attrs = self.class.columns.filter_map do |c|
          c.name unless SKIP_TYPE.include?(c.type)
        end
      end

      text = []
      attrs.each do |attribute|
        next unless respond_to?(attribute)

        value = send(attribute).to_s.strip
        next if value.blank?

        text << if values_only
                  value
                else
                  [t(attribute), value].join(": ")
                end
      end
      text.join("\n")
    end

    private

    def to_string_hash(*attrs, locale_prefix: nil)
      Jbuilder.new do |json|
        attrs.each do |attribute|
          value = send(attribute)
          next if value.blank?

          locale = [locale_prefix, attribute].compact.join(".")
          json.set!(t(locale), value)
        end
      end.attributes!
    end
  end
  # rubocop:enable Metrics/BlockLength

  module ClassMethods
    def to_string(name, attributes:)
      define_method :"to_string_#{name}" do
        to_s(*Array(attributes))
      end

      define_method :"to_string_hash_#{name}" do
        to_string_hash(*Array(attributes), locale_prefix: name)
      end

      define_method :"to_string_json_#{name}" do
        to_string_hash(*Array(attributes), locale_prefix: name).to_json
      end

      define_method :"to_string_toon_#{name}" do
        to_string_hash(*Array(attributes), locale_prefix: name).to_toon
      end
    end
  end
end
