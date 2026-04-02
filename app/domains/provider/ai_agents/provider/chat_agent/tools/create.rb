# frozen_string_literal: true

module Provider
  module ChatAgent::Tools
    class Create < Assistant::BaseTool
      description "Create a new #{Provider.t(:term)} record"

      param :name, desc: "#{Provider.t(:full_name)}", required: true
      param :address, desc: "#{Provider.t(:full_address)}", required: true
      param :email, desc: "#{Provider.t(:email)}", required: false
      param :phone, desc: "#{Provider.t(:msisdn)}", required: true
      param :birth_date, desc: "string date time in ISO8601 format, query when was the #{Provider.t(:term)} #{Provider.t(:birth_date)}", required: true

      def execute(name:, address: nil, email: nil, phone: nil, birth_date: nil)
        pro = Profile.new(name: name, birth_date: birth_date)

        if pro.valid?(:setup_default_working_hours)
          pro.contacts.number!(identity: phone) if phone.present?
          pro.contacts.address!(identity: address) if address.present?
          pro.contacts.email!(identity: email) if email.present?
          pro.save(context: :setup_default_working_hours)

          pro.create_activity(:create, owner: @chat.account)
          "Success: #{Provider.t(:term)} created #{pro.to_string_toon_ai}"
        else
          "Failure: Invalid #{pro.errors.full_messages.to_sentence} "
        end

      rescue => e
        { tool: self.name, error: e.message }
      end
    end
  end
end
