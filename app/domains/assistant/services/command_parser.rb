# frozen_string_literal: true

module Assistant
  # Deterministic recognizer for the structured commands the chat frontend emits
  # via useCommandTemplates.js (e.g. "start Jane #Qabc Massage #SVC-AB with Cruz #PAB").
  #
  # When a message matches one of the known command grammars exactly, the
  # Orchestrator can run the corresponding tool chain directly and skip all three
  # LLM round-trips. On any non-match #match returns nil and the caller falls
  # through to the normal LLM pipeline — so this is purely opportunistic.
  #
  # Codes are passed through verbatim to the tools, which resolve them:
  #   Q… → Calendar::Event hashid   P… → Provider::Profile#code
  #   SVC-… → Catalog::Service#code
  #
  # The grammars mirror the literal text the templates produce (lowercase
  # keywords). Anything else — including hand-typed variants — falls through.
  module CommandParser
    Match = Data.define(:intent, :slots)

    FINISH_RE         = /\Afinish the session for (?<name>.+?) #(?<session_code>Q[\w-]+)\z/
    START_RE          = Regexp.new(
      '\Astart (?<name>.+?) #(?<session_code>Q[\w-]+) ' \
      '(?<svc_name>.+?) #(?<service_code>SVC-[\w-]+) ' \
      'with (?<pro>.+?) #(?<provider_code>P[\w-]+)\z'
    )
    QUEUE_NEW_RE      = /\Aqueue customer (?<name>.+?) for (?<pro>.+?) #(?<provider_code>P[\w-]+)\z/
    QUEUE_NEW_BARE_RE = /\Aqueue customer (?<name>.+?)\z/

    # Ordered: :queue_new (with provider) must precede :queue_new_bare so the
    # "… for … #P…" form wins over the bare-name form.
    GRAMMAR = [
      [:finish, FINISH_RE, ->(m) { {session_code: m[:session_code]} }],
      [
        :start,
        START_RE,
        ->(m) { {session_code: m[:session_code], provider_code: m[:provider_code], service_codes: [m[:service_code]]} }
      ],
      [:queue_new, QUEUE_NEW_RE, ->(m) { {full_name: m[:name].strip, provider_code: m[:provider_code]} }],
      [:queue_new_bare, QUEUE_NEW_BARE_RE, ->(m) { {full_name: m[:name].strip} }]
    ].freeze

    module_function

    # @return [Match, nil]
    def match(message)
      text = message.to_s.strip
      return nil if text.empty?

      GRAMMAR.each do |intent, regex, builder|
        next unless (m = regex.match(text))

        return Match.new(intent: intent, slots: builder.call(m))
      end
      nil
    end
  end
end
