# Cable
Short description and motivation.

⏺ Here's what was created and why:

  ---
  File structure inside the engine:
  engines/cable/app/channels/cable/
    application_cable/
      connection.rb   ← authenticates via Devise warden
      channel.rb      ← base channel all others inherit from
    chat_channel.rb   ← example channel scoped by conversation_id

  connection.rb — uses env["warden"] to pull the authenticated Account from Devise's
  session. Rejects unauthenticated WebSocket connections.

  chat_channel.rb — streams from cable:chat:<conversation_id>. Client subscribes with
  { channel: "Cable::ChatChannel", conversation_id: "123" } and calls speak to
  broadcast.

  engine.rb — registers Cable::ApplicationCable::Connection as the Action Cable
  connection class via an initializer, so Action Cable uses the engine's connection
  instead of looking in the main app.

  routes.rb — mounts the Action Cable server at /ws within the engine (so the full
  path becomes /ws when the engine is mounted at /).

  Client-side usage:
  import consumer from "@rails/actioncable"

  const channel = consumer.subscriptions.create(
    { channel: "Cable::ChatChannel", conversation_id: "42" },
    {
      received(data) { console.log(data) },
      speak(message) { this.perform("speak", { message }) }
    }
  )

## Usage
How to use my plugin.

## Installation
Add this line to your application's Gemfile:

```ruby
gem "cable"
```

And then execute:
```bash
$ bundle
```

Or install it yourself as:
```bash
$ gem install cable
```

## Contributing
Contribution directions go here.

## License
The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
