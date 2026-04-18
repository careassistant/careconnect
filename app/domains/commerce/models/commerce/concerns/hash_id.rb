# frozen_string_literal: true

module Commerce
  module HashID
    extend ActiveSupport::Concern

    class_methods do

      def hashid(salt:, length: 4, prefix: nil, code_charset: "ABDEFGHJKLMNQRSTUVWXYZ123456789")
        hashid_salt = Organization.current.hashid_salt('Order')
        define_method :"hashid" do
          [
            prefix.is_a?(String) ? prefix : (prefix.respond_to?(:call) ? prefix.call(self) : nil),
            Hashids.new(
              hashid_salt,
              length,
              code_charset
            ).encode(id.to_s)
          ].compact.join
        end

        define_singleton_method(:find_by_hashid) do |value|
          sep = prefix.is_a?(String) ? prefix : (prefix.respond_to?(:call) ? prefix.call : nil)
          encoded = value.split(sep, 2).last
          id = Hashids.new(hashid_salt, length, code_charset).decode(encoded).first
          find(id)
        end
      end
    end
  end
end
