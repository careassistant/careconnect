# frozen_string_literal: true

require "rails_helper"

module Assistant
  RSpec.describe ChatAskJob, type: :job do
    let!(:account) { create(:account) }

    before do
      Current.account      = account
      Current.organization = Organization.current
      # Default: IntentRouter falls through so existing tests exercise the supervisor path.
      # Override per-context when testing the MoE path directly.
      allow(Assistant::IntentRouter).to receive(:new).and_wrap_original do |_orig, *|
        instance_double(Assistant::IntentRouter, routed?: false)
      end
    end

    describe "#perform" do
      # chatai in the job is an Assistant::Chat record (returned by ChatAI.find_or_create_by!).
      # idle_chat? and status_closed!/status_error! all live on Assistant::Chat.

      context "when IntentRouter routes directly (MoE path)" do
        before do
          allow_any_instance_of(Assistant::Chat).to receive(:idle_chat?).and_return(false)
          router_double = instance_double(Assistant::IntentRouter, routed?: true, execute: nil)
          allow(Assistant::IntentRouter).to receive(:new).and_return(router_double)
        end

        it "calls router.execute instead of chatai.ask" do
          router_double = instance_double(Assistant::IntentRouter, routed?: true, execute: nil)
          allow(Assistant::IntentRouter).to receive(:new).and_return(router_double)

          expect(router_double).to receive(:execute)
          expect_any_instance_of(Assistant::Chat).not_to receive(:ask)
          described_class.new.perform(account.id, {"message" => "show waiting list"})
        end
      end

      context "when IntentRouter falls through (supervisor path)" do
        before do
          allow_any_instance_of(Assistant::Chat).to receive(:idle_chat?).and_return(false)
          allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(double("reply"))
          router_double = instance_double(Assistant::IntentRouter, routed?: false)
          allow(Assistant::IntentRouter).to receive(:new).and_return(router_double)
        end

        it "falls through to chatai.ask" do
          expect_any_instance_of(Assistant::Chat).to receive(:ask).with("Hello")
          described_class.new.perform(account.id, {"message" => "Hello"})
        end
      end

      context "when chatai is not idle" do
        before do
          allow_any_instance_of(Assistant::Chat).to receive(:idle_chat?).and_return(false)
          allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(double("reply"))
        end

        it "calls ask with the message" do
          expect_any_instance_of(Assistant::Chat).to receive(:ask).with("Hello")
          described_class.new.perform(account.id, {"message" => "Hello"})
        end

        it "does not close the current chatai" do
          expect_any_instance_of(Assistant::Chat).not_to receive(:status_closed!)
          described_class.new.perform(account.id, {"message" => "Hello"})
        end

        it "sets Current.account to the found account" do
          described_class.new.perform(account.id, {"message" => "Hello"})
          expect(Current.account).to eq(account)
        end
      end

      context "when chatai is idle for more than 1 hour" do
        before do
          # Match any keyword args — the exact timestamp shifts between setup and execution
          allow_any_instance_of(Assistant::Chat).to receive(:idle_chat?).with(hash_including(:since)).and_return(true)
          allow_any_instance_of(Assistant::Chat).to receive(:status_closed!)
          allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(double("reply"))
        end

        it "closes the current chatai and opens a fresh one" do
          expect_any_instance_of(Assistant::Chat).to receive(:status_closed!)
          described_class.new.perform(account.id, {"message" => "Hello"})
        end

        it "still calls ask after opening a new chatai" do
          expect_any_instance_of(Assistant::Chat).to receive(:ask).with("Hello")
          described_class.new.perform(account.id, {"message" => "Hello"})
        end
      end

      context "when RubyLLM::BadRequestError is raised" do
        before do
          allow_any_instance_of(Assistant::Chat).to receive(:idle_chat?).and_return(false)
          allow_any_instance_of(Assistant::Chat).to receive(:ask).and_raise(RubyLLM::BadRequestError)
        end

        it "marks the chatai as error" do
          expect_any_instance_of(Assistant::Chat).to receive(:status_error!)

          begin
            described_class.new.perform(account.id, {"message" => "bad request"})
          rescue RubyLLM::BadRequestError
            nil
          end
        end

        it "re-raises the error" do
          expect do
            described_class.new.perform(account.id, {"message" => "bad request"})
          end.to raise_error(RubyLLM::BadRequestError)
        end
      end

      context "when the account does not exist" do
        it "raises ActiveRecord::RecordNotFound" do
          expect do
            described_class.new.perform(-1, {"message" => "Hello"})
          end.to raise_error(ActiveRecord::RecordNotFound)
        end
      end
    end

    describe "#chatai" do
      subject(:job) { described_class.new }

      before do
        allow_any_instance_of(Assistant::Chat).to receive(:idle_chat?).and_return(false)
        allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(double("reply"))
        job.perform(account.id, {"message" => "test"})
      end

      it "finds or creates an Assistant::Chat record for the account scoped to ChatAI" do
        expect(Assistant::Chat.where(account: account, agent: "Assistant::ChatAI")).to be_exist
      end
    end

    describe "enqueueing" do
      it "can be enqueued with account_id and data" do
        expect do
          described_class.perform_later(account.id, {"message" => "Hello"})
        end.to have_enqueued_job(described_class).with(account.id, {"message" => "Hello"})
      end
    end
  end
end
