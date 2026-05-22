# frozen_string_literal: true

module Assistant
  ParsedDispatchResponse = Struct.new(:status, :confirmation_message, :prompt, :tool_names) do
    def self.empty
      @empty ||= new(nil, "", "", [].freeze).freeze
    end

    def self.from(response)
      from_content(response&.content)
    end

    def self.from_content(content)
      raw = case content
            when Hash then content
            when String then safe_parse(content)
            end
      return empty unless raw.is_a?(Hash)

      h = raw.with_indifferent_access
      new(
        h["status"].presence,
        h["confirmation_message"].to_s,
        h["prompt"].to_s,
        Array(h["tool_names"]).map(&:to_s)
      )
    end

    def self.safe_parse(string)
      JSON.parse(string)
    rescue JSON::ParserError
      nil
    end
  end
end
