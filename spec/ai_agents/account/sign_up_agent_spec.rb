# frozen_string_literal: true

require "rails_helper"

RSpec.describe Account::SignUpAgent, type: :agent do
  let(:agent) { described_class.new(conversation: conversation) }
  let(:assistant) { agent.assistant }

  around(:each, :april_22_2025) do |example|
    travel_to(Time.zone.parse("April 22 2025 9am")) do
      example.run
    end
  end

  context "deepseek", :deepseek, :april_8_2025, type: :llm_chat, vcr: {match_requests_on: %i[method uri]} do
    describe "Account confirmation procedure" do
      let!(:account) { create(:account, skip_confirmation: false, id: 1, name: "", confirmation_token: "FqhXipspAxR2xjH-Nnvm") }
      let!(:messenger_contact) { create(:contact_messenger) }
      let!(:conversation) { create(:conversation_record, owner: messenger_contact, channel: messenger_contact) }

      let!(:graph_facebook_com) do
        stub_request(:post, "https://graph.facebook.com/859431750835924/messages?access_token=MESSENGER_ASSISTANT_TOKEN")
          .to_return(status: 200, body: "{}", headers: {"Content-Type" => "application/json;charset=utf-8"})
      end

      context "with valid confirmation token" do
        it "confirms an account and creates an organization", :public_tenant do
          expect do
            llm_chat("hello")
            llm_chat(account.confirmation_token)
            llm_chat(
              "qen empaces " \
              "thompson barbershop " \
              "catmon malolos bulacan " \
              "mr boris suave"
            )
            account.reload
            messenger_contact.reload
          end.to change(account, :confirmed?).to(be_truthy)
            .and change(account.affiliations.where_roles(:owner), :count).by(1)
            .and change(messenger_contact, :owner).to(eq(account))
            .and change(account.contacts, :messenger).to(eq(messenger_contact))
            .and change(Organization, :count).by(1)
            .and change(Contact::Address, :count).by(1)

          Organization.switch do
            expect(Conversation::Record.status_archived).to be_any
            expect(Conversation::Record.status_archived).to be_any
            expect(Provider::Profile.all).to be_empty
            expect(Calendar::WorkingHour.all).to be_empty
          end

          Organization.switch("thompson-barbershop-malolos-ph") do |org|
            expect(Provider::Profile.count).to be(1)
            expect(Provider::Profile.first.working_hours).to be_any
            expect(org.working_hours).to be_any
          end
        end
      end

      context "when account is currently linked to organization" do
        let!(:account) { create(:account, skip_confirmation: false, id: 1, name: "", confirmation_token: "FqhXipspAxR2xjH-Nnvm") }
        let!(:org) { Organization.first }

        it "confirms an account", :public_tenant do
          org.affiliations.where_roles(:user).register(account: account)
          expect do
            llm_chat("hello")
            llm_chat(account.confirmation_token)
            llm_chat(
              "qen empaces " \
              "thompson barbershop " \
              "catmon malolos bulacan "
            )
            account.reload
            messenger_contact.reload
          end.to change(account, :confirmed?).to(be_truthy)
            .and change(messenger_contact, :owner).to(eq(account))
            .and change(account.contacts, :messenger).to(eq(messenger_contact))

          expect(Organization.count).to eq(1)
        end
      end
    end
  end
end
