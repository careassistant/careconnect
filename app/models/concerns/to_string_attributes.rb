# frozen_string_literal: true

module ToStringAttributes
  extend ActiveSupport::Concern

  included do
    # This method will convert the record to a string representation
    def to_s(*attrs, values_only: false)
      attrs = self.class.columns.filter_map { |c| c.name unless [:vector, :uuid].include?(c.type) } if attrs.empty?

      text = []
      attrs.each do |attribute|
        value = send(attribute).to_s.strip
        next if value.blank?

        text << if values_only
                  value
                else
                  [self.class.human_attribute_name(attribute), value].join(": ")
                end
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
  end

  module ClassMethods
    def to_string(name, attributes:)
      define_method :"to_string_#{name}" do
        to_s(*Array(attributes))
      end

      define_method :"to_string_json_#{name}" do
        to_string_json(*Array(attributes))
      end
    end
  end
end
