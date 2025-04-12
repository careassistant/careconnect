# frozen_string_literal: true

module Contact
  class Address < Record
    include FullAddress

    before_validation do
      self.identity = Hashids.new(full_address).encode(Time.zone.now.year)
    end
  end
end
