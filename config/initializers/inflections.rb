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
  inflect.acronym "MSISDN"
  inflect.acronym "URL"
  inflect.acronym "GQL"
  inflect.acronym "HTML"
  inflect.acronym "SMS"
  inflect.acronym "SES"
  inflect.acronym "AI"
  inflect.acronym "LLM"
  inflect.acronym "SPA"
  inflect.acronym "API"
  inflect.uncountable %w[home]
end

# "ID" cannot be a global acronym — it breaks ActionMailbox::InboundEmail::MessageId
# (and any other gem that uses mixed-case Id). Map only the app files that need it.
Rails.autoloaders.main.inflector.inflect(
  "hash_id" => "HashID"
)
