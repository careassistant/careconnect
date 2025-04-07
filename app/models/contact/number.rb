# frozen_string_literal: true

module Contact
  class Number < Record
    self.ignored_columns = %i[address_line_1 address_line_2 state city zipcode country-code]
  end
end
