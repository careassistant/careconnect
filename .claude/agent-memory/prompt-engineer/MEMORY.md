# Memory Index

- [feedback_mistral_small_tool_loop.md](feedback_mistral_small_tool_loop.md) — Mistral-small loops on tool failures; use concrete per-procedure examples, not abstract "stop" rules
- [feedback_sub_agent_tool_halt.md](feedback_sub_agent_tool_halt.md) — Terminal SubAgentTools must inject :assistant message into @chat then halt; halt alone silences the user reply
- [project_agent_architecture.md](project_agent_architecture.md) — ChatAI orchestrator + domain sub-agents; tool contracts, status enum, known prompt gaps
- [project_actor_agent.md](project_actor_agent.md) — ActorAgent v3 prompt design: queue_customer→event_id gap, Mistral loop failure modes, narration conventions
