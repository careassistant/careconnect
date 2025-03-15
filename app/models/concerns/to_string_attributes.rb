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
  end

  module ClassMethods
    def to_string(name, attributes:)
      define_method :"to_string_#{name}" do
        to_s(*Array(attributes))
      end
    end
  end
end
