# frozen_string_literal: true

module FaradayConnection
  POOL_SIZE = 15

  extend ActiveSupport::Concern

  included do
    delegate :post, :get, to: :class
  end

  module ClassMethods
    def connection_to(url)
      @conn ||= Faraday.new(url, headers: {"Content-Type" => "application/json"}) do |builder|
        # faraday.request :url_encoded # form-encode POST params
        builder.response :logger, Rails.logger, bodies: Rails.env.development?

        builder.adapter(:net_http_persistent, pool_size: POOL_SIZE) do |http|
          # yields Net::HTTP::Persistent
          http.idle_timeout = 100
        end

        # Sets the Content-Type header to application/json on each request.
        # Also, if the request body is a Hash, it will automatically be encoded as JSON.
        builder.request :json

        # Parses JSON response bodies.
        # If the response body is not valid JSON, it will raise a Faraday::ParsingError.
        builder.response :json

        # Raises an error on 4xx and 5xx responses.
        builder.response :raise_error, include_request: true
      end
    end

    [:get, :post].each do |action|
      define_method(action) do |path, &block|
        @conn.send(action, path) do |req|
          json_body = Jbuilder.encode(&block)
          req.body  = json_body
        end
      rescue Faraday::Error => e
        Rails.logger.tagged(error: "Faraday::Error", path: path.split("?").first) do
          Rails.logger.error(e.response_body)
        end
        e
      end
    end
  end
end
