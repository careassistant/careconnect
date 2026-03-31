---
name: RuboCop Configuration and Patterns
description: Common RuboCop offenses and their fixes in the Care Connect project
type: project
---

## Frequently Triggered Offenses

### Layout Offenses (Easy Auto-Correct)
- **Layout/ExtraSpacing**: Assignment operators not aligned. Auto-corrected with `-a`.
- **Layout/SpaceInsideHashLiteralBraces**: Spaces inside `{ }` in enums. Auto-corrected with `-a`.
- **Layout/HashAlignment**: Multi-line hash keys not aligned. Auto-corrected with `-a`.

### Rails/Code Quality Offenses
- **Rails/Blank**: Use `if blank?` instead of `unless present?`. Auto-corrected with `-A` (unsafe).
- **Metrics/MethodLength**: Methods exceeding 25 lines. Requires manual refactoring by extracting helper methods.
- **Metrics/PerceivedComplexity**: Methods with complexity > 10. Requires manual refactoring to reduce decision branches.
- **Metrics/BlockLength**: Blocks exceeding 25 lines. Extract into separate methods.

## Key Refactoring Patterns

### Complex Method Extraction
When a method has high complexity and length (e.g., `Commission.generate_from`):
1. Extract iterative calculations into private helper methods that return hashes of accumulated values
2. Use immutable returns (hash) instead of mutating parameters
3. Keep the main method as an orchestrator that calls helpers and delegates logic

**Example**: `Commission.generate_from` was refactored:
- Main method: orchestrates order iteration and commission creation
- Helper `calculate_commission_for`: calculates totals for a single order
- Helper `accumulate_item_amounts`: accumulates amounts for a single order item

## Project-Specific Configuration
- Max line length: default (80 or 120 - not verified yet)
- Max method length: 25 lines
- Max perceived complexity: 10
- Extensions: rubocop-rspec, rubocop-rspec_rails (suggested but may not be configured)

## Recommendation
For future refactoring: Always extract large iterative blocks into methods that return aggregate results. This naturally reduces both line count and cyclomatic complexity.
