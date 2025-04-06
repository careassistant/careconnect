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
  end

  def confirm_account(account_code:, account_name:, organization_name:, organization_address:)
    account = Account.find(account_code)

    account.name = account_name

    org = Organization.new(name: organization_name, address: organization_address)
    org.validate!(:create_tenant)

    Organization.transaction do
      channel.owner   = account
      channel.primary = true
      channel.save!(context: :owner)

      raise ConfirmFailure, account_code unless account.confirm

      org.save!(context: :create_tenant)
      account.affiliations.create!(organization: org, roles: [:owner])
    end

    [
      "Success:",
      account.to_string_json_signup,
      org.to_string_json_signup
    ].join("\n")
  rescue ConfirmFailure
    "Failure: #{Account.t(:term)} #{account.errors.full_messages}"
  rescue ActiveRecord::RecordNotFound
    "Failure: #{Account.t(:term)} #{Account.t(:code)} does not exists"
  end
end
