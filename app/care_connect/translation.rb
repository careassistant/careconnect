# frozen_string_literal: true

module Translation
  MISSING_TRANSLATION = -1

  extend ActiveSupport::Concern

  included do
    delegate :t, :l, to: :class
  end

  module ClassMethods
    def t(attribute, **)
      attribute = attribute.to_s

      defaults = []

      if attribute.include?(".")
        namespace, _, attribute = attribute.to_s.rpartition(".")
        namespace.tr!(".", "/")
        defaults << :"care_connect.#{to_s.underscore}/#{namespace}.#{attribute}"
      end

      translation_ancestors.map do |klass|
        defaults << :"care_connect.#{klass.to_s.underscore}.#{attribute}"

        module_name = to_s.deconstantize
        defaults << :"care_connect.#{module_name.underscore}.#{attribute}" if module_name.present?
      end

      defaults << :"care_connect.attributes.#{attribute}"
      defaults << MISSING_TRANSLATION

      translation = I18n.t(defaults.shift, count: 1, **, default: defaults)
      translation = attribute.humanize if translation == MISSING_TRANSLATION
      translation
    end

    def l(...)
      I18n.l(...)
    end

    private

    # Set the lookup ancestors for ActiveModel.
    def translation_ancestors # :nodoc:
      klass   = self
      classes = [klass]
      return classes if klass == ActiveRecord::Base

      if klass.respond_to? :base_class?
        classes << klass = klass.superclass until klass.base_class?
      end
      classes
    end
  end
end
