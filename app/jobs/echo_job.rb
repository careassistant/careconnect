# frozen_string_literal: true

class EchoJob < ApplicationJob
  queue_as :default

  def perform(*args)
    puts Apartment::Tenant.current
    puts args.inspect
  end
end
