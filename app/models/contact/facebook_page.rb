# frozen_string_literal: true

module Contact
  # INFO: this represents the organization facebook page
  # ----------------------------------------------------
  class FacebookPage < Record

    self.ignored_columns = %i[address_line_1 address_line_2 state city zipcode country-code]

    class << self

    end
  end
end
