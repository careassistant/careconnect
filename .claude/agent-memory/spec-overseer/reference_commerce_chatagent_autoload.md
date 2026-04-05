---
name: Commerce::ChatAgent autoload workaround
description: Commerce ai_agents files lack a commerce/ subdirectory under the autoload root — Zeitwerk maps them as ChatAgent not Commerce::ChatAgent; must use Kernel.load with pre-defined namespace in specs
type: reference
---

`app/domains/commerce/ai_agents/` is the Zeitwerk autoload root. Unlike `Calendar`, which has its
files under `calendar/` (e.g. `calendar/chat_agent.rb` → `Calendar::ChatAgent`), Commerce agent
files live directly in the root without a subdirectory (e.g. `chat_agent.rb` → Zeitwerk expects
`ChatAgent`, not `Commerce::ChatAgent`).

This means `Commerce::ChatAgent` and `Commerce::ChatAgent::Tools::*` are **never autoloaded** by
Zeitwerk in the test environment.

**Workaround for specs:**

Pre-define the namespace modules at the top of the spec file (before `RSpec.describe`), then use
`Kernel.load` to load the tool files in the right order (base before the tool class):

```ruby
module Commerce
  module ChatAgent
    module Tools; end
  end
end

ai_agents_dir = Rails.root.join("app/domains/commerce/ai_agents")
Kernel.load ai_agents_dir.join("chat_agent/tools/base.rb")
Kernel.load ai_agents_dir.join("chat_agent/tools/add_line_item.rb")
```

Load order matters: `base.rb` must come before any tool class that inherits from `Base`.

**Root fix (not done yet):** Move Commerce ai_agent files into a `commerce/` subdirectory inside
`app/domains/commerce/ai_agents/` to match the Calendar pattern and enable normal autoloading.
