# frozen_string_literal: true

class Account::SignUpTool < ApplicationTool
  option :conversation
  option :channel, default: -> { conversation.channel }

  class ConfirmFailure < StandardError; end

  # INFO: Account search unconfirmed account
  # ----------------------------------------
  define_function :search_unconfirmed_account,
    description: "Search unconfirmed #{Account.t(:term)}" do
    property :confirmation_token,
      type: "string",
      description: "#{Account.t(:confirmation_token)}",
      required: true
  end

  def search_unconfirmed_account(confirmation_token:)
    account = Account.find_by!(confirmation_token: confirmation_token)
    [
      "Success:",
      account.to_string_json_signup
    ].join("\n")
  rescue ActiveRecord::RecordNotFound
    "Failure: #{Account.t(:term)} #{Account.t(:confirmation_token)} does not exists"
  end

  # INFO: Account confirm account
  # ----------------------------------------
  define_function :confirm_account,
    description: "Confirm #{Account.t(:term)}" do
    property :account_code,
      type: "string",
      description: "#{Account.t(:code)}",
      required: true
    property :account_name,
      type: "string",
      description: "#{Account.t(:name)}",
      required: true
    property :organization_name,
      type: "string",
      description: "#{Organization.t(:name)}",
      required: true
    property :organization_address,
      type: "string",
      description: "#{Organization.t(:address)}",
      required: true
    property :profile_name,
      type: "string",
      description: "#{Provider.t(:term)} #{Provider.t(:full_name)}, defaults to account_name value",
      required: true
  end

  def confirm_account(account_code:, account_name:, organization_name:, organization_address:, profile_name: nil)
    account = Account.find(account_code)

    account.name = account_name

    org = Organization.new(name: organization_name, address: organization_address)
    org.validate!(:create_tenant)
    pro = Provider::Profile.new(name: profile_name)
    pro.validate!

    conversation.channel_typing_on
    Organization.transaction do
      org.save!(context: :create_tenant)
      channel.owner   = account
      channel.primary = true
      channel.save!(context: :owner)

      conversation.channel_typing_on
      raise ConfirmFailure, account_code unless account.confirm

      account.affiliations.create!(organization: org, roles: [:owner])
    end

    org.switch!
    pro.save!(context: :setup_default_working_hours)

    Organization.switch { conversation.status_archived! }

    conversation.channel_typing_off

    # NOTE: subsribe to reply.compose_message
    conversation.channel.events.subscribe("reply.compose_message") do |event|
      json = event[:json]
      json.quick_replies [:show_available_pros, :queue_customer] do |quick_reply|
        json.content_type "text"
        json.title conversation.channel.t(:"quick_replies.#{quick_reply}")
        json.payload quick_reply
      end
    end
    [
      "Success:",
      account.to_string_json_signup,
      pro.to_string_json_ai,
      org.to_string_json_signup
    ].join("\n")
  rescue ActiveRecord::RecordInvalid => e
    conversation.channel_typing_off
    record = e.record
    "Failure: #{record.t(:term)} #{record.errors.full_messages.to_sentence}"
  rescue ConfirmFailure
    conversation.channel_typing_off
    "Failure: #{Account.t(:term)} #{account.errors.full_messages.to_sentence}"
  rescue ActiveRecord::RecordNotFound
    conversation.channel_typing_off
    "Failure: #{Account.t(:term)} #{Account.t(:code)} does not exists"
  rescue Apartment::TenantExists
    conversation.channel_typing_off
    "Failure: #{Organization.t(:term)} #{org.tenant_name} exists"
  rescue => e
    conversation.channel_typing_off
    "Failure: #{e}"
  end
end
