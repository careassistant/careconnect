# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/demo/organization_reseeder")

RSpec.describe Demo::OrganizationReseeder do
  let(:organization) { Organization.current }
  # Demo::Seeder books a queue event at Time.zone.now, and provider working hours
  # end at 23:00 (see spec/lib/demo/seeder_spec.rb) — freeze to a safe mid-day time
  # so this spec doesn't intermittently fail depending on the wall clock.
  let(:seeding_time) { Time.zone.local(2024, 3, 12, 10, 0, 0) }

  describe "#call" do
    context "when the organization has an admin account" do
      let(:admin_account) { create(:account) }
      let!(:affiliation) do
        create(:affiliation, account: admin_account, organization: organization).tap { |a| a.roles.set!(:admin) }
      end

      it "seeds the demo dataset" do
        travel_to(seeding_time) do
          expect { described_class.new(organization: organization).call }
            .to change(Provider::Profile, :count).by(5)
        end
      end

      it "does not create or destroy any accounts" do
        travel_to(seeding_time) do
          expect { described_class.new(organization: organization).call }
            .not_to change(Account, :count)
        end
      end

      it "wipes prior demo content on a second run instead of duplicating it" do
        travel_to(seeding_time) do
          described_class.new(organization: organization).call
          expect { described_class.new(organization: organization).call }
            .not_to change(Provider::Profile, :count)
        end
      end
    end

    context "when the organization has no admin affiliation" do
      it "raises NoAdminAccountError without deleting existing content" do
        create(:catalog_service)
        expect { described_class.new(organization: organization).call }
          .to raise_error(Demo::OrganizationReseeder::NoAdminAccountError)
        expect(Catalog::Service.count).to eq(1)
      end
    end
  end
end
