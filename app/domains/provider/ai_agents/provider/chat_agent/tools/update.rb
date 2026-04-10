# frozen_string_literal: true

module Provider
  module ChatAgent::Tools
    class Update < Assistant::BaseTool
      description "Update an existing #{Profile.t(:term)} record"

      param :code, desc: Profile.t(:code).to_s, required: true
      param :name, desc: Profile.t(:full_name).to_s, required: false
      param :address, desc: Profile.t(:full_address).to_s, required: false
      param :email, desc: Profile.t(:email).to_s, required: false
      param :phone, desc: Profile.t(:msisdn).to_s, required: false
      param :birth_date,
        desc: "string date time in ISO8601 format, query when was the #{Profile.t(:term)} #{Profile.t(:birth_date)}",
        required: false

      def execute(code:, **attrs)
        pro    = Profile.browse.find_by!(code: code)
        params = {name: attrs[:name], age: attrs[:age], birth_date: attrs[:birth_date]}

        apply_params(pro, params)
        update_contacts(pro, attrs)

        if pro.valid? && pro.save
          pro.create_activity(:update, owner: @chat.account, params: params.compact)
          halt(
            {
              status: :done,
              message: "Success: #{Provider.t(:term)} updated",
              data: {type: "provider", toon: pro.to_string_toon_ai}
            }.to_json
          )
        else
          halt({status: :done, message: "Failure: #{pro.errors.full_messages.to_sentence}"}.to_json)
        end
      rescue ActiveRecord::RecordNotFound
        halt(
          {
            status: :done,
            message: "Failure: #{Provider.t(:term)}'s #{Provider.t(:code)} #{code} does not exists"
          }.to_json
        )
      rescue => e
        halt({status: :done, message: "Error: #{e.message}"}.to_json)
      end

      private

      def apply_params(pro, params)
        params.each do |attr, value|
          next if value.blank?

          pro.send(:"#{attr}=", value)
        end
      end

      def update_contacts(pro, attrs)
        pro.contacts.number.update(identity: attrs[:phone]) if attrs[:phone].present?
        pro.contacts.address.update(full_address: attrs[:address]) if attrs[:address].present?
        pro.contacts.email.update(identity: attrs[:email]) if attrs[:email].present?
      end
    end
  end
end
