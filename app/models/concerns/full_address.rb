# frozen_string_literal: true

module FullAddress
  extend ActiveSupport::Concern

  # rubocop:disable Metrics/BlockLength
  included do
    def full_address=(value)
      return if value.blank?

      # https://github.com/openvenues/libpostal#parser-labels
      parsed_address = Postal::Parser.parse_address(value).to_h { |h| [h[:label], h[:value]] }

      parsed_country = parsed_address.delete(:country)
      if parsed_country.present?
        country = Country[parsed_country] || Country[Country.find_all_by(:unofficial_names, parsed_country).keys.first]
      end

      country ||= Country["PH"]

      self.address_line_1 = [
        parsed_address[:house],
        parsed_address[:category],
        parsed_address[:near],
        parsed_address[:house_number],
        parsed_address[:road],
        parsed_address[:unit],
        parsed_address[:level],
        parsed_address[:staircase],
        parsed_address[:entrance],
        parsed_address[:po_box]
      ].compact.join(" ")

      self.zipcode      = parsed_address.delete(:postcode)
      self.city         = parsed_address.delete(:city)
      self.state        = parsed_address.delete(:state)
      self.country_code = country&.alpha2
    end

    def full_address
      [
        [address_line_1, address_line_2].compact.join(" ").strip,
        city,
        state,
        [country_code, zipcode].compact.join(" ").strip
      ].compact_blank.join(", ")
    end
  end
  # rubocop:enable Metrics/BlockLength
end
