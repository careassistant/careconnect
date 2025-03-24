# frozen_string_literal: true

module ToStringAttributes
  extend ActiveSupport::Concern

  included do
    # This method will convert the record to a string representation
    def to_s(*attrs)
      attrs = self.class.columns.filter_map { |c| c.name unless [:vector, :uuid].include?(c.type) } if attrs.empty?

      text = []
      attrs.each do |attribute|
        value = send(attribute)
        next if value.blank?

        text << [self.class.human_attribute_name(attribute), value.to_s.strip].join(": ")
      end
      text.join("\n")
    end

    private

    def to_string_json(*attrs)
      Jbuilder.encode do |json|
        attrs.each do |attribute|
          value = send(attribute)
          next if value.blank?

          json.set!(self.class.human_attribute_name(attribute), value)
        end
      end
    end

    def to_string_values(*attrs)
      text = []
      attrs.each do |attribute|
        value = send(attribute)
        next if value.blank?

        text << value
      end
      text.join("\n")
    end
  end

  module ClassMethods
    def to_string(name, attributes:)
      define_method :"to_string_#{name}" do
        to_s(*Array(attributes))
      end

      define_method :"to_string_json_#{name}" do
        to_string_json(*Array(attributes))
      end

      define_method :"to_string_values_#{name}" do
        to_string_json(*Array(attributes))
      end
    end
  end
end
