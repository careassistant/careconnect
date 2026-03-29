# frozen_string_literal: true

module Provider
  module ChatAgent::Tools
    class Update < Assistant::BaseTool
      description "Create a new #{Profile.t(:term)} record"

      param :code, desc: "#{Profile.t(:code)}", required: true
      param :name, desc: "#{Profile.t(:full_name)}", required: false
      param :address, desc: "#{Profile.t(:full_address)}", required: false
      param :email, desc: "#{Profile.t(:email)}", required: false
      param :phone, desc: "#{Profile.t(:msisdn)}", required: false
      param :birth_date, desc: "string date time in ISO8601 format, query when was the #{Profile.t(:term)} #{Profile.t(:birth_date)}", required: false

      def execute(code:, name: nil, age: nil, address: nil, email: nil, phone: nil, birth_date: nil)
        pro = Profile.browse.find_by!(code: code)

        params = { name: name, age: age, birth_date: birth_date }

        params.each do |attr, value|
          next if value.blank?
          pro.send(:"#{attr}=", value)
        end

        pro.contacts.number.update(identity: phone) if phone.present?
        pro.contacts.address.update(full_address: address) if address.present?
        pro.contacts.email.update(identity: email) if email.present?

        if pro.valid? && pro.save
          pro.create_activity(:update, owner: @chat.account, params: params.compact)
          "Success: #{Provider.t(:term)} updated #{pro.to_string_toon_ai}"
        else
          "Failure: #{pro.errors.full_messages.to_sentence}"
        end
      rescue ActiveRecord::RecordNotFound
        "Failure: #{Provider.t(:term)}'s #{Provider.t(:code)} #{code} does not exists"
      rescue => e
        { tool: self.name, error: e.message }
      end
    end
  end
end
