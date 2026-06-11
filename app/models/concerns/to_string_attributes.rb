# frozen_string_literal: true

module ToStringAttributes
  extend ActiveSupport::Concern

  SKIP_TYPE = [:vector, :uuid, :tsvector].freeze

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

  def to_string_hash(*attrs, root_name: nil, **kwargs)
    Jbuilder.new do |json|
      if root_name.present?
        json.set!(root_name.is_a?(TrueClass) ? model_name.element : root_name) do
          jbuild_attributes(json, attrs, **kwargs)
        end
      else
        jbuild_attributes(json, attrs, **kwargs)
      end
    end.attributes!
  end

  private

  def jbuild_attributes(json, attrs, locale_prefix: nil, locale: true, compact: true)
    attrs.each do |attribute|
      name = attribute
      name = t([locale_prefix, attribute].compact.join(".")) if locale
      # WARN: special mapping of hashid to id
      name = 'id' if attribute == :hashid
      value = resolve_value(send(attribute), locale_prefix)
      next if value.blank? && compact
      json.set!(name, value)
    end

    yield(json) if block_given?
  end

  def resolve_value(resolved, name)
    if resolved.respond_to?(:"to_string_hash_#{name}")
      resolved.send(:"to_string_hash_#{name}")
    elsif resolved.is_a?(Money)
      resolved.to_hash
    elsif resolved.is_a?(Enumerable)
      resolved.map { |value| resolve_value(value, name) }
    else
      resolved
    end
  end

  module ClassMethods
    def to_string(name, attributes:, locale: true)
      define_method :"to_string_#{name}" do
        to_s(*Array(attributes))
      end

      define_method :"to_string_hash_#{name}" do |**kwargs|
        to_string_hash(
          *Array(attributes),
          locale_prefix: name,
          locale: locale,
          **kwargs
        )
      end

      define_method :"to_string_json_#{name}" do |**kwargs|
        to_string_hash(
          *Array(attributes),
          locale_prefix: name,
          locale: locale,
          **kwargs
        ).to_json
      end

      # define_method :"to_string_toon_#{name}" do |**kwargs|
      #   to_string_hash(
      #     *Array(attributes),
      #     locale_prefix: name,
      #     root_name: model_name.element,
      #     locale: false,
      #     compact: false,
      #     **kwargs
      #   ).to_toon
      # end
    end
  end
end
