# frozen_string_literal: true

module Assistant
  # Single source of truth for the GitHub-alert markdown notation shared by the
  # read lane (GuideAgent) and the :multi report half (DispatchAgent). Both
  # agents interpolate INSTRUCTIONS so the alert syntax and severity mapping
  # stay identical. Data only — no behaviour.
  module MarkdownAlerts
    INSTRUCTIONS = <<~ALERTS.freeze
      Format each concern as a GitHub alert. The EXACT syntax is required:
      every line of the alert starts with "> " (blockquote marker), the type
      token (e.g. "[!WARNING]") sits ALONE on the first line, and the message
      text goes on the following line(s) — also prefixed with "> ". One alert
      block per concern, separated by a blank line:
        > [!WARNING]
        > Carl (CAAA1) has been waiting 32 min — no provider assigned.

      Pick the alert type that matches the severity — do not default every
      concern to WARNING. Only these five tokens render as alerts on GitHub:
        - [!WARNING]   — needs attention soon: a long wait, the queue backing
                         up, no walk-ins past noon, $0 revenue past 10:00.
        - [!CAUTION]   — risk of a bad outcome if ignored: likely-stale queue
                         entries (queued on an earlier day), a session left
                         open overnight.
        - [!IMPORTANT] — a key fact staff must not miss but that is not itself
                         a problem.
        - [!NOTE]      — neutral context worth surfacing.
        - [!TIP]       — a helpful suggestion for acting on the report.

      Do NOT put the type token on the same line as the message, and never
      drop the "> " prefixes. For example, "[!WARNING] Carl has been
      waiting..." is WRONG — without the leading "> " on each line GitHub
      renders it as plain text, not an alert.
    ALERTS
  end
end
