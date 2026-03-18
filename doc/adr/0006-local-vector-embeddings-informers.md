# ADR 0006 — Local Vector Embeddings with Informers (ONNX)

## Status

Accepted

## Context

Several models (`Customer::Record`, `Provider::Profile`, `Patient::Record`,
`Calendar::Event`) support semantic similarity search to power features like
"find similar customers" and natural-language record lookup from AI agents.

Vector embeddings are needed to populate `pgvector` columns. The options were:

1. **External embedding API** (e.g. OpenAI `text-embedding-3-small`) — requires a
   network call per record save, adds latency, cost, and an external dependency.
2. **Local model via `informers` gem** — runs an ONNX model in-process using
   `torch-rb` (libtorch), with no network calls and zero per-embedding cost.

## Decision

Use the **`informers` gem** to run the `intfloat/multilingual-e5-large` model locally
in-process. The model is loaded once (lazy singleton) and called synchronously on
`before_save` via the `VectorEmbedding` concern:

```ruby
module VectorEmbedding::Model
  MODEL_ID = "intfloat/multilingual-e5-large"

  def model
    @model ||= Informers.pipeline("embedding", MODEL_ID)
  end

  def embed(input)
    model.call(input)
  end
end
```

The embedding text is built from a configurable list of attributes via
`embedding_attributes`, serialized to a plain string by `ToStringAttributes`.

Similarity search uses `pgvector`'s HNSW index via the `neighbor` gem:

```ruby
Model.nearest_neighbors(:embedding, Model.embed(query), distance: "cosine").limit(25)
```

`hnsw.ef_search = 300` is set at connection time for higher recall.

The `multilingual-e5-large` model was chosen over `all-MiniLM-L6-v2` (the original
choice, left in comments) for better multilingual support given the app's
Philippine/English audience.

## Consequences

**Positive**
- Zero per-embedding API cost and no network latency on saves.
- Works fully offline and in air-gapped environments (production EC2 instance).
- Multilingual model handles mixed English/Filipino text naturally.

**Negative / Trade-offs**
- `torch-rb` requires `libtorch` 2.6 to be installed and linked at build time,
  adding significant complexity to Dockerfiles (separate `Dockerfile.libtorch` base
  image) and local setup.
- The model must be downloaded and cached before first use
  (`rails informers:download_model`); the Docker build process commits the cached
  model into a separate `cached-model` image layer.
- Model is loaded into the Rails process memory — increases RAM usage. On the
  production `c8g.large` instance this is a known trade-off.
- Changing the embedding model (e.g. upgrading to a newer architecture) requires
  re-embedding all existing records — a bulk migration.
