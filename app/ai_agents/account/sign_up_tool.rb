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
    account      = Account.find(account_code)
    account.name = account_name

    # INFO: if account is linked to an existing organization
    # skip creating a new organization
    # TODO: maybe check if organization name is the same??
    created_org, created_pro = organization_user_account(account) do
      org = Organization.new(name: organization_name, address: organization_address)
      org.validate!(:create_tenant)
      pro = Provider::Profile.new(name: profile_name)
      pro.validate!

      Organization.transaction do
        org.save!(context: :create_tenant)

        associate_channel_to(account)

        raise ConfirmFailure, account_code unless account.confirm

        account.affiliations.create!(organization: org, roles: [:owner])
      end

      org.switch!
      pro.save!(context: :setup_default_working_hours)
      [org, pro]
    end

    Organization.switch { conversation.status_archived! }

    # NOTE: add "quick_replies" into the payment
    conversation.channel.events.subscribe("messenger.reply.compose_message") do |event|
      json = event[:json]
      json.quick_replies [:show_available_pros, :queue_customer] do |quick_reply|
        json.content_type "text"
        json.title conversation.channel.t(:"quick_replies.#{quick_reply}")
        json.payload quick_reply
      end
    end

    # NOTE: configure messenger persistent channel
    conversation.events.subscribe("replied_to_channel") do |event|
      channel = event[:channel]
      case channel
      when Contact::Messenger
        channel.set_persistent_menu(by: conversation)
      end
    end

    [
      "Success:",
      account.to_string_json_signup,
      created_pro&.to_string_json_ai,
      created_org.to_string_json_signup
    ].compact.join("\n")
  rescue ActiveRecord::RecordInvalid => e
    record = e.record
    "Failure: #{record.t(:term)} #{record.errors.full_messages.to_sentence}"
  rescue ConfirmFailure
    "Failure: #{Account.t(:term)} #{account.errors.full_messages.to_sentence}"
  rescue ActiveRecord::RecordNotFound
    "Failure: #{Account.t(:term)} #{Account.t(:code)} does not exists"
  rescue Apartment::TenantExists
    "Failure: #{Organization.t(:term)} #{org.tenant_name} exists"
  rescue => e
    raise if Rails.env.test?
    Sentry.capture_exception(e)
    "Failure: #{e}"
  end

  def organization_user_account(account)
    return yield unless account.organizations.any?

    associate_channel_to(account)

    raise ConfirmFailure, account_code unless account.confirm

    org = account.organizations.first
    org.switch!
    [org, nil]
  end

  def associate_channel_to(account)
    channel.owner   = account
    channel.primary = true
    channel.save!(context: :owner)
  end
end
