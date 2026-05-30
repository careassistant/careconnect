# frozen_string_literal: true

# Be sure to restart your server when you modify this file.

# Add new inflection rules using the following format. Inflections
# are locale specific, and you may define rules for as many different
# locales as you wish. All of these examples are active by default:
# ActiveSupport::Inflector.inflections(:en) do |inflect|
#   inflect.plural /^(ox)$/i, "\\1en"
#   inflect.singular /^(ox)en/i, "\\1"
#   inflect.irregular "person", "people"
#   inflect.uncountable %w( fish sheep )
# end

# These inflection rules are supported but not enabled by default:
# ActiveSupport::Inflector.inflections(:en) do |inflect|
#   inflect.acronym "RESTful"
# end

ActiveSupport::Inflector.inflections(:en) do |inflect|
  # WARN: has some issues https://github.com/rails/rails/issues/40068#issuecomment-681077785
  # inflect.acronym "ID"

  inflect.acronym "MSISDN"
  inflect.acronym "URL"
  inflect.acronym "GQL"
  inflect.acronym "HTML"
  inflect.acronym "SMS"
  inflect.acronym "SES"
  inflect.acronym "AI"
  inflect.acronym "LLM"
  inflect.acronym "SPA"
  inflect.acronym "ID"
  inflect.acronym "API"
  inflect.uncountable %w[home]
end
