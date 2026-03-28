# frozen_string_literal: true

module Commerce
  module ReceiptNumberSequencing
    extend ActiveSupport::Concern

    class_methods do
      def receipt_number_sequence(prefix:)
        @seqno_prefix   = prefix
        @seqno_sequence = "#{table_name}_receipt_numbers_seq"

        validates :receipt_number, uniqueness: true, allow_nil: true
        before_create :assign_seqno
      end

      attr_reader :seqno_prefix, :seqno_sequence
    end

    private

    def assign_seqno
      klass               = self.class
      next_val            = klass.connection.select_value(
        "SELECT nextval(#{klass.connection.quote(klass.seqno_sequence)})"
      )
      self.receipt_number = format("%s-%d-%04d", klass.seqno_prefix, Time.current.year, next_val)
    end
  end
end
