# frozen_string_literal: true

require "rails_helper"

RSpec.describe Organization, type: :model do
  describe "#hashid_salt" do
    subject(:org) { build(:organization) }

    let(:secret) { Rails.application.secret_key_base }

    it "returns a string concatenating tenant_name, secret_key_base, and value" do
      expect(org.hashid_salt("my_value")).to eq("#{org.tenant_name}#{secret}my_value")
    end

    it "returns a String" do
      expect(org.hashid_salt("x")).to be_a(String)
    end

    context "when two organizations have different tenant_names" do
      let(:org_a) { build(:organization, tenant_name: "acme-test-01") }
      let(:org_b) { build(:organization, name: "Beta Corp", tenant_name: "beta-corp-01") }

      it "produces different salts for the same value" do
        expect(org_a.hashid_salt("same")).not_to eq(org_b.hashid_salt("same"))
      end
    end

    context "when the same organization uses different values" do
      it "produces different salts" do
        expect(org.hashid_salt("alpha")).not_to eq(org.hashid_salt("beta"))
      end
    end
  end

  describe "currency" do
    it "defaults to PHP for a new record" do
      expect(Organization.new.currency).to eq("PHP")
    end
  end

  describe ".ensure_extension_in_schema" do
    let(:conn) { instance_double(ActiveRecord::ConnectionAdapters::AbstractAdapter) }

    def stub_quote(name)
      allow(conn).to receive(:quote).with(name).and_return("'#{name}'")
    end

    context "when the extension is not installed" do
      before do
        stub_quote("vector")
        allow(conn).to receive(:execute)
          .with("SELECT extnamespace::regnamespace AS schema FROM pg_extension WHERE extname = 'vector'")
          .and_return([])
        allow(conn).to receive(:execute)
          .with(%(CREATE EXTENSION "vector" SCHEMA shared_extensions;))
      end

      it "creates the extension in the given schema" do
        described_class.ensure_extension_in_schema(conn, "vector", "shared_extensions")

        expect(conn).to have_received(:execute)
          .with(%(CREATE EXTENSION "vector" SCHEMA shared_extensions;))
      end

      it "does not run ALTER EXTENSION" do
        described_class.ensure_extension_in_schema(conn, "vector", "shared_extensions")

        expect(conn).not_to have_received(:execute)
          .with(a_string_including("ALTER EXTENSION"))
      end
    end

    context "when the extension is installed in a different schema" do
      before do
        stub_quote("vector")
        allow(conn).to receive(:execute)
          .with("SELECT extnamespace::regnamespace AS schema FROM pg_extension WHERE extname = 'vector'")
          .and_return([{"schema" => "public"}])
        allow(conn).to receive(:execute)
          .with(%(ALTER EXTENSION "vector" SET SCHEMA shared_extensions;))
      end

      it "moves the extension to the correct schema" do
        described_class.ensure_extension_in_schema(conn, "vector", "shared_extensions")

        expect(conn).to have_received(:execute)
          .with(%(ALTER EXTENSION "vector" SET SCHEMA shared_extensions;))
      end

      it "does not run CREATE EXTENSION" do
        described_class.ensure_extension_in_schema(conn, "vector", "shared_extensions")

        expect(conn).not_to have_received(:execute)
          .with(a_string_including("CREATE EXTENSION"))
      end
    end

    context "when the extension is already in the correct schema" do
      before do
        stub_quote("vector")
        allow(conn).to receive(:execute)
          .with("SELECT extnamespace::regnamespace AS schema FROM pg_extension WHERE extname = 'vector'")
          .and_return([{"schema" => "shared_extensions"}])
      end

      it "does not run CREATE EXTENSION or ALTER EXTENSION" do
        described_class.ensure_extension_in_schema(conn, "vector", "shared_extensions")

        expect(conn).not_to have_received(:execute)
          .with(a_string_including("CREATE EXTENSION"))
        expect(conn).not_to have_received(:execute)
          .with(a_string_including("ALTER EXTENSION"))
      end
    end
  end

  describe ".setup_shared_extensions" do
    let(:conn) { instance_double(ActiveRecord::ConnectionAdapters::AbstractAdapter) }

    before do
      allow(ActiveRecord::Base).to receive(:connection).and_return(conn)
      allow(conn).to receive(:execute)
      allow(described_class).to receive(:ensure_extension_in_schema)
    end

    it "creates the shared_extensions schema" do
      described_class.setup_shared_extensions

      expect(conn).to have_received(:execute)
        .with("CREATE SCHEMA IF NOT EXISTS shared_extensions;")
    end

    it "grants usage on shared_extensions to public" do
      described_class.setup_shared_extensions

      expect(conn).to have_received(:execute)
        .with("GRANT usage ON SCHEMA shared_extensions to public;")
    end

    it "creates the paradedb schema" do
      described_class.setup_shared_extensions

      expect(conn).to have_received(:execute)
        .with("CREATE SCHEMA IF NOT EXISTS paradedb;")
    end

    it "grants usage on paradedb to public" do
      described_class.setup_shared_extensions

      expect(conn).to have_received(:execute)
        .with("GRANT usage ON SCHEMA paradedb to public;")
    end

    it "ensures hstore is in shared_extensions" do
      described_class.setup_shared_extensions

      expect(described_class).to have_received(:ensure_extension_in_schema)
        .with(conn, "hstore", "shared_extensions")
    end

    it "ensures uuid-ossp is in shared_extensions" do
      described_class.setup_shared_extensions

      expect(described_class).to have_received(:ensure_extension_in_schema)
        .with(conn, "uuid-ossp", "shared_extensions")
    end

    it "ensures vector is in shared_extensions" do
      described_class.setup_shared_extensions

      expect(described_class).to have_received(:ensure_extension_in_schema)
        .with(conn, "vector", "shared_extensions")
    end

    it "ensures pg_search is in paradedb" do
      described_class.setup_shared_extensions

      expect(described_class).to have_received(:ensure_extension_in_schema)
        .with(conn, "pg_search", "paradedb")
    end
  end

  describe "#switch" do
    let(:org) { Organization.first }
    let!(:affiliation) { create(:affiliation, organization: org) }

    before { org.account_affiliation = affiliation }

    it "updates switched_at on the account_affiliation" do
      expect { org.switch { } }
        .to change { affiliation.reload.switched_at }.from(nil)
    end

    it "stamps switched_at to the current time" do
      travel_to(Time.current) do
        org.switch { }
        expect(affiliation.reload.switched_at).to eq(Time.current)
      end
    end

    it "yields control inside the tenant" do
      yielded = false
      org.switch { yielded = true }
      expect(yielded).to be true
    end

    context "when no block is given" do
      it "returns nil without raising" do
        expect(org.switch).to be_nil
      end
    end

    context "when account_affiliation is nil" do
      before { org.account_affiliation = nil }

      it "does not raise" do
        expect { org.switch { } }.not_to raise_error
      end
    end
  end

  describe "#switch!" do
    let(:org) { Organization.first }
    let!(:affiliation) { create(:affiliation, organization: org) }

    before { org.account_affiliation = affiliation }

    it "updates switched_at on the account_affiliation" do
      expect { org.switch! }
        .to change { affiliation.reload.switched_at }.from(nil)
    end

    it "stamps switched_at to the current time" do
      travel_to(Time.current) do
        org.switch!
        expect(affiliation.reload.switched_at).to eq(Time.current)
      end
    end

    context "when account_affiliation is nil" do
      before { org.account_affiliation = nil }

      it "does not raise" do
        expect { org.switch! }.not_to raise_error
      end
    end
  end

  describe "#create_tenant!" do
    subject(:org) { build(:organization, tenant_name: "test-create-tenant-01") }

    before do
      allow(described_class).to receive(:setup_shared_extensions)
      allow(Apartment::Tenant).to receive(:create).and_yield
      allow(described_class).to receive(:setup_commerce_seq_numbers)
      allow_any_instance_of(ActiveRecord::ConnectionAdapters::AbstractAdapter)
        .to receive(:execute)
        .with(a_string_including("SEQUENCE"))
    end

    it "calls setup_shared_extensions before creating the tenant" do
      order = []
      allow(described_class).to receive(:setup_shared_extensions) { order << :setup }
      allow(Apartment::Tenant).to receive(:create) { order << :create }

      org.create_tenant!

      expect(order).to eq(%i[setup create])
    end

    it "calls setup_shared_extensions" do
      org.create_tenant!

      expect(described_class).to have_received(:setup_shared_extensions)
    end

    it "creates the apartment tenant with the organization tenant_name" do
      org.create_tenant!

      expect(Apartment::Tenant).to have_received(:create).with("test-create-tenant-01")
    end
  end
end
