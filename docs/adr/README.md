# Architecture Decision Records

This directory contains ADRs (Architecture Decision Records) for care_connect.
Each ADR documents a significant architectural decision: the context that led to it,
the decision made, and its consequences.

| #    | Title                                              | Status   |
|------|----------------------------------------------------|----------|
| 0001 | PostgreSQL schema-based multi-tenancy              | Accepted |
| 0002 | Single-table inheritance for Contact types         | Accepted |
| 0003 | Dual-layer conversation state (Redis + PostgreSQL) | Accepted |
| 0004 | LangchainRb for AI agent orchestration             | Superseded |
| 0005 | DeepSeek as default LLM provider                  | Accepted |
| 0006 | Local vector embeddings with Informers (ONNX)      | Accepted |
| 0007 | Facebook Messenger as primary chat interface       | Accepted |
| 0008 | GoodJob for background job processing              | Accepted |
| 0009 | VCR cassettes for LLM integration testing          | Accepted |
| 0010 | Kamal for containerized deployment                 | Accepted |
| 0011 | SubAgentTool inject-then-halt pattern              | Accepted |
| 0012 | InvoiceItem reference is only set for single-order invoices | Accepted |
