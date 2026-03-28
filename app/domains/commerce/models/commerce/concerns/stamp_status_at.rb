# frozen_string_literal: true

module Commerce
  module StampStatusAt
    extend ActiveSupport::Concern

    included do
      before_save :stamp_status_timestamp, if: [:status_changed?, :status_at_exists?]

      private
      def stamp_status_timestamp
        self["#{status}_at"] = Time.current
      end

      def status_at_exists?
        attributes.key?("#{status}_at")
      end
    end
  end
end
