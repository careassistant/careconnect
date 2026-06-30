# frozen_string_literal: true

module Assistant
  module CategoryCentroids # rubocop:disable Metrics/ModuleLength
    # Embeddable categories only. :multi is detected algorithmically;
    # :out_of_scope has no centroid — it is the LLM-fallback result.
    EXAMPLES = {
      customer_ops: [
        "add John Smith",
        "create a new customer",
        "update Alice's phone number",
        "edit customer Maria",
        "register new patient",
        "new customer",
        "customer details"
      ].freeze,
      session_ops: [
        "walk-in John with Alice",
        "queue Carl",
        "add patient to queue",
        "start session",
        "begin session for John",
        "finish session S-ABC",
        "end session",
        "complete session",
        "who is in session",
        "add hair gel to order",
        "add product to order O-ABC",
        "which providers are available",
        "list available providers"
      ].freeze,
      analytics: [
        "report",
        "daily report",
        "status update",
        "how's today going",
        "give me today's stats",
        "summary",
        "today's overview",
        "dashboard",
        "what happened today",
        "how many customers today",
        "revenue this week",
        "revenue last month",
        "top services by revenue",
        "top services by revenue this week",
        "which services earned the most this month",
        "revenue by service",
        "service revenue breakdown",
        "services ranking by revenue",
        "busiest provider this week",
        "orders by status",
        "list Alice's sessions",
        "show unpaid invoices",
        "average session duration this week",
        "chart average session duration",
        "average session duration per provider",
        "chart a provider's average session duration this week",
        "chart John's average session duration this week",
        "Alice's average session duration",
        "Maria's average session duration this week",
        "how long are sessions on average",
        "session duration by provider this week",
        "sessions per day this week",
        "sessions per provider this month",
        "number of sessions per day",
        "chart a provider's sessions this week",
        "chart revenue by day",
        "graph today's revenue"
      ].freeze,
      lookup: [
        "find Bob",
        "search for Alice",
        "look up customer John",
        "is Alice free",
        "is provider Alice available",
        "what's Bob's phone number",
        "who's in the queue",
        "who's waiting",
        "show the waiting list",
        "show me Bob's details"
      ].freeze,
      attendance_ops: [
        "mark Jane late today",
        "record Pedro as tardy today",
        "flag provider P-ABC as tardy",
        "Maria was late this morning",
        "mark provider late",
        "record John as late",
        "set Alice tardy for today",
        "log that the provider was late today",
        "mark Jane absent today",
        "Pedro is sick today",
        "Maria on emergency leave",
        "John can't come in today",
        "mark provider unavailable",
        "Alice called in sick"
      ].freeze,
      meta: [
        "what can you do",
        "help",
        "what are your capabilities",
        "how do you work",
        "what can I ask you",
        "what do you support",
        "what are your features",
        "what commands do you have",
        "what are the types of customer",
        "what does patronage mean",
        "walk-in vs regular customer",
        "what is a walk-in",
        "how do I start a session",
        "how do I queue a customer",
        "how do I mark a provider late",
        "how does the queue work",
        "explain how sessions work",
        "when is a concern raised"
      ].freeze,
      affirmative: [
        "yes",
        "y",
        "ok",
        "okay",
        "sure",
        "go ahead",
        "do it",
        "proceed",
        "confirm",
        "sige",
        "oo",
        "sounds good",
        "alright",
        "let's do it",
        "absolutely",
        "of course",
        "yeah",
        "yep",
        "go for it",
        "please do"
      ].freeze,
      negative: [
        "no",
        "n",
        "cancel",
        "stop",
        "wait",
        "don't",
        "huwag",
        "hindi",
        "nope",
        "never mind",
        "not now",
        "forget it",
        "actually no",
        "hold on",
        "cancel that",
        "abort"
      ].freeze,
      # Elliptical / referentially-incomplete follow-ups that only make sense
      # against a prior turn — used by DiscourseContinuity to detect that the
      # current message *continues* the previous subject rather than starting
      # a new one.
      continuation: [
        "compare from last week",
        "what about last month",
        "and the previous week",
        "how about yesterday",
        "vs last week",
        "same but for revenue",
        "what about Alice",
        "and for Bob",
        "now by provider",
        "group by service",
        "break it down by day",
        "per day instead",
        "split it by status",
        "just the top 5",
        "only today",
        "filter to this week",
        "exclude walk-ins",
        "also include that",
        "instead show the chart",
        "as a graph",
        "the previous one",
        "go back",
        "more detail on that",
        "expand that",
        "what about the others",
        "and the rest"
      ].freeze,
      # Self-contained requests that name their own subject — the contrastive
      # counterpart to :continuation.
      new_request: [
        "report avg revenue",
        "revenue this week",
        "top services by revenue",
        "how many customers today",
        "average session duration this week",
        "sessions per provider this month",
        "list today's queue",
        "who's in the queue",
        "create a new customer",
        "add John Smith",
        "update Alice's phone number",
        "register new patient",
        "how many walk-ins today",
        "queue Carl",
        "start session for John",
        "finish session S-ABC",
        "add hair gel to order",
        "find Bob",
        "look up customer Maria",
        "is provider Alice available",
        "what's Bob's phone number",
        "mark Jane late today",
        "Pedro is sick today",
        "show unpaid invoices",
        "orders by status",
        "what can you do"
      ].freeze
    }.freeze

    # The categories whose examples are shipped to the browser classifier:
    # the intent centroids plus the two discourse-shape centroids. Affirmative /
    # negative live only in the server-side ConfirmGate and are never exported.
    FRONTEND_CATEGORIES = (CentroidClassifier::INTENT_CATEGORIES + %i[continuation new_request]).freeze

    module_function

    def for(category)
      centroids[category] ||= compute_centroid(EXAMPLES.fetch(category))
    end

    # The example set the browser classifier is built from — the single source of
    # truth for both the exported `examples.json` and the version hash below.
    def frontend_examples
      FRONTEND_CATEGORIES.index_with { |category| EXAMPLES.fetch(category) }
    end

    # Content hash of the exported example set. The browser bundle embeds this in
    # every prediction; the server only trusts a prediction whose version matches,
    # so a stale frontend bundle (examples changed, centroids not rebuilt) fails
    # safe back to server-side classification.
    def version
      @version ||= Digest::SHA256.hexdigest(JSON.generate(frontend_examples))
    end

    def preload!
      EXAMPLES.each_key do |category|
        self.for(category)
        example_embeddings(category)
      end
    end

    def example_embeddings(category)
      example_embeddings_cache[category] ||=
        EXAMPLES.fetch(category).map { |example| normalize(Embedder.call(example)) }
    end

    def example_embeddings_cache
      @example_embeddings_cache ||= {}
    end

    def centroids
      @centroids ||= {}
    end

    def compute_centroid(examples)
      embeddings = examples.map { |e| Embedder.call(e) }
      dimension  = embeddings.first.size
      raise ArgumentError, "Inconsistent embedding dimensions" unless embeddings.all? { |e| e.size == dimension }

      sum                                                          = Array.new(dimension, 0.0)
      embeddings.each { |emb| emb.each_with_index { |v, i| sum[i] += v } }
      normalize(sum.map { |v| v / embeddings.size })
    end

    def normalize(vector)
      magnitude = Math.sqrt(vector.sum { |v| v**2 })
      return vector if magnitude.zero?

      vector.map { |v| v / magnitude }
    end
  end
end
