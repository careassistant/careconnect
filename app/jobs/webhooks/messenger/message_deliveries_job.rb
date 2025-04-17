# frozen_string_literal: true

module Webhooks
  module Messenger
    class MessageDeliveriesJob < ApplicationJob
      include Redis::Objects
      include GoodJob::ActiveJobExtensions::Concurrency

      good_job_control_concurrency_with(
        # Maximum number of unfinished jobs to allow with the concurrency key
        # Can be an Integer or Lambda/Proc that is invoked in the context of the job
        total_limit: 10,

        # Or, if more control is needed:
        # Maximum number of jobs with the concurrency key to be
        # concurrently enqueued (excludes performing jobs)
        # Can be an Integer or Lambda/Proc that is invoked in the context of the job
        enqueue_limit: 10,

        # Maximum number of jobs with the concurrency key to be
        # concurrently performed (excludes enqueued jobs)
        # Can be an Integer or Lambda/Proc that is invoked in the context of the job
        perform_limit: 10,

        # # Maximum number of jobs with the concurrency key to be enqueued within
        # # the time period, looking backwards from the current time. Must be an array
        # # with two elements: the number of jobs and the time period.
        # enqueue_throttle: [10, 1.minute],

        # # Maximum number of jobs with the concurrency key to be performed within
        # # the time period, looking backwards from the current time. Must be an array
        # # with two elements: the number of jobs and the time period.
        # perform_throttle: [100, 1.hour],

        # NOTE: Under heavy load, the total number of jobs may exceed the
        # sum of `enqueue_limit` and `perform_limit` because of race conditions
        # caused by imperfectly disjunctive states. If you need to constrain
        # the total number of jobs, use `total_limit` instead. See #378.

        # A unique key to be globally locked against.
        # Can be String or Lambda/Proc that is invoked in the context of the job.
        #
        # If a key is not provided GoodJob will use the job class name.
        #
        # To disable concurrency control, for example in a subclass, set the
        # key explicitly to nil (e.g. `key: nil` or `key: -> { nil }`)
        #
        # If you provide a custom concurrency key (for example, if concurrency is supposed
        # to be controlled by the first job argument) make sure that it is sufficiently unique across
        # jobs and queues by adding the job class or queue to the key yourself, if needed.
        #
        # Note: When using a model instance as part of your custom concurrency key, make sure
        # to explicitly use its `id` or `to_global_id` because otherwise it will not stringify as expected.
        #
        # Note: Arguments passed to #perform_later can be accessed through Active Job's `arguments` method
        # which is an array containing positional arguments and, optionally, a kwarg hash.
        key: lambda {
          "#{Apartment::Tenant.current}-#{self.class.name}-#{queue_name}"
        }
      )

      queue_as :default

      sorted_set :queued_messages, expiration: 2.weeks.to_i, global: true
      sorted_set :failed_messages, expiration: 3.days.to_i, global: true

      delegate :queued_messages, :failed_messages, to: :class

      # WARN: executes on public tenant
      def perform
        return false unless queued_messages.any?

        chat_messages_with_scores = from(:queued_messages)
        respond_to(chat_messages_with_scores) do |messenger_contact, recipient, messages|
          Organization.switch(messenger_contact.tenant_name) do
            route = RouteMessaging.new(messenger_contact: messenger_contact, recipient: recipient)
            messages.compact.each do |messaging|
              route.call(messaging)
            end

            route.done
          end
        end
      rescue => e
        chat_messages_with_scores.each do |json, _score|
          failed_messages[json] = Time.now.utc.to_f
        end

        logger.tagged(job: self.class.name) do
          logger.error(e.to_s)
        end
        raise e
      end

      def from(source_messages)
        count = send(source_messages).count
        key   = send(source_messages).key

        messages_with_scores = send(source_messages).redis.zpopmin(key, count)
        count == 1 ? [messages_with_scores] : messages_with_scores
      end

      def respond_to(messages_with_scores)
        messaging_entries = []
        sender_ids        = []
        recipient_ids     = []

        messages_with_scores.each do |json, _score|
          entries = JSON.parse(json).fetch("messaging")
          entries.each do |entry|
            sender_ids << entry.dig("sender", "id")
            recipient_ids << entry.dig("recipient", "id")
          end
          messaging_entries << entries
        end
        messaging_entries.flatten!

        # NOTE: query all contact messenger by identifier
        senders = Contact::Messenger.where(identity: sender_ids).index_by(&:identity)

        # NOTE: query all recipients by identifier
        recipients = Contact::FacebookPage.where(identity: recipient_ids).index_by(&:identity)

        # NOTE: nil recipient for MESSENGER_ASSISTANT_PAGE_ID
        recipients[MessengerAssistant::FacebookPage.new.page_id.to_s] = nil

        for_each_messenger_messages(messaging_entries) do |key, messages|
          sender_id, recipient_id = key
          # WARN: skip for UNIDENTIFIED recipient_id
          next unless recipients.key?(recipient_id)

          messenger_contact = senders[sender_id] || Contact::Messenger.create(identity: sender_id)
          recipient         = recipients[recipient_id]

          yield(messenger_contact, recipient, messages)
        end
      end

      def for_each_messenger_messages(entries, &)
        entries.flatten.group_by do |messaging|
          [
            messaging.dig("sender", "id"),
            messaging.dig("recipient", "id")
          ]
        end.each(&)
      end

      class << self
        def receive(message_hash)
          return unless message_hash["object"] == "page"

          tap do
            message_hash["entry"].each do |entry|
              queued_messages[entry.to_json] = Time.now.utc.to_f
            end
          end
        end
      end
    end
  end
end
