# frozen_string_literal: true

module HashID
  extend ActiveSupport::Concern

  class_methods do # rubocop:disable Metrics/BlockLength
    # rubocop:disable Metrics/MethodLength, Metrics/PerceivedComplexity
    def hashid(salt:, length: 4, prefix: nil, code_charset: "ABDEFGHJKLMNQRSTUVWXYZ123456789")
      define_method :hashid do
        return nil if id.blank?

        hashids = Hashids.new(Organization.current.hashid_salt(salt), length, code_charset)
        [
          if prefix.is_a?(String)
            prefix
          else
            (prefix.respond_to?(:call) ? prefix.call(self) : nil)
          end,
          hashids.encode(id)
        ].compact.join
      end

      define_singleton_method(:find_by_hashid) do |values, skip_invalid: false|
        hashids = Hashids.new(Organization.current.hashid_salt(salt), length, code_charset)
        sep     = if prefix.is_a?(String)
                    prefix
                  else
                    (prefix.respond_to?(:call) ? prefix.call : nil)
                  end

        decoded_ids = Array(values).filter_map do |value|
          hashids.decode(value.split(sep, 2).last).first
        rescue Hashids::InputError
          skip_invalid ? nil : raise
        end

        return nil if decoded_ids.blank?

        decoded_ids.one? ? find(decoded_ids.first) : find(decoded_ids)
      end
    end
    # rubocop:enable Metrics/MethodLength, Metrics/PerceivedComplexity
  end
end
