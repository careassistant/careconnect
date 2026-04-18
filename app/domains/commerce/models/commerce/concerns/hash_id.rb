# frozen_string_literal: true

module Commerce
  module HashID
    extend ActiveSupport::Concern

    class_methods do

      def hashid(salt:, length: 4, prefix: nil, code_charset: "ABDEFGHJKLMNQRSTUVWXYZ123456789")
        hashids = Hashids.new(Organization.current.hashid_salt('Order'), length, code_charset)

        define_method :"hashid" do
          [
            prefix.is_a?(String) ? prefix : (prefix.respond_to?(:call) ? prefix.call(self) : nil),
            hashids.encode(id.to_s)
          ].compact.join
        end

        define_singleton_method(:find_by_hashid) do |values|
          sep = prefix.is_a?(String) ? prefix : (prefix.respond_to?(:call) ? prefix.call : nil)

          decoded_ids = Array(values).map { |value|
            hashids.decode(value.split(sep, 2).last).first
          }

          decoded_ids.one? ? find(decoded_ids.first) : find(decoded_ids)
        end
      end
    end
  end
end
