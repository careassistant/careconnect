import { Feedback } from "@/components/Feedback";
import { Prose } from "@/components/Prose";
import { Heading } from "@/components/Heading";
import { Properties, Property, Row, Col } from "@/components/mdx";

function CodeBlock({
  title,
  tag,
  label,
  children,
}: {
  title?: string;
  tag?: string;
  label?: string;
  children: string;
}) {
  const headerLabel = [tag, label].filter(Boolean).join(" ");
  const displayTitle = title || headerLabel;

  return (
    <div className="my-6 overflow-hidden rounded-2xl bg-zinc-900 shadow-md dark:ring-1 dark:ring-white/10">
      {displayTitle && (
        <div className="flex min-h-12 flex-wrap items-start gap-x-4 border-b border-zinc-700 bg-zinc-800 px-4 dark:border-zinc-800 dark:bg-transparent">
          {title && (
            <h3 className="mr-auto pt-3 text-xs font-semibold text-white">
              {title}
            </h3>
          )}
          {headerLabel && (
            <span className="pt-3 pb-3 font-mono text-xs text-zinc-400">
              {headerLabel}
            </span>
          )}
        </div>
      )}
      <div className="not-prose relative">
        <pre className="overflow-x-auto p-4 text-xs text-white">
          <code>{children}</code>
        </pre>
      </div>
    </div>
  );
}

export function MessagesPage() {
  return (
    <article className="flex h-full flex-col pt-16 pb-10">
      <Prose className="flex-auto">
        <h1>Messages</h1>

        <p className="lead">
          Messages are what conversations are made of in Protocol — they are the
          basic building blocks of your conversations with your Protocol
          contacts. On this page, we&apos;ll dive into the different message
          endpoints you can use to manage messages programmatically.
        </p>

        <Heading level={2} id="the-message-model">
          The message model
        </Heading>

        <Properties>
          <Property name="id" type="string">
            Unique identifier for the message.
          </Property>
          <Property name="conversation_id" type="string">
            Unique identifier for the conversation the message belongs to.
          </Property>
          <Property name="contact" type="object">
            The contact object for the contact who sent the message.
          </Property>
          <Property name="message" type="string">
            The message content.
          </Property>
          <Property name="reactions" type="array">
            An array of reaction objects associated with the message.
          </Property>
          <Property name="attachments" type="array">
            An array of attachment objects associated with the message.
          </Property>
          <Property name="read_at" type="timestamp">
            Timestamp of when the message was read.
          </Property>
          <Property name="created_at" type="timestamp">
            Timestamp of when the message was created.
          </Property>
        </Properties>

        <hr />

        <Heading
          level={2}
          id="list-all-messages"
          tag="GET"
          label="/v1/messages"
        >
          List all messages
        </Heading>

        <Row>
          <Col>
            <p>
              This endpoint allows you to retrieve a paginated list of all your
              messages (in a conversation if a conversation id is provided). By
              default, a maximum of ten messages are shown per page.
            </p>

            <h3>Optional attributes</h3>

            <Properties>
              <Property name="conversation_id" type="string">
                Limit to messages from a given conversation.
              </Property>
              <Property name="limit" type="integer">
                Limit the number of messages returned.
              </Property>
            </Properties>
          </Col>
          <Col sticky>
            <CodeBlock title="Request" tag="GET" label="/v1/messages">
              {`curl -G https://api.protocol.chat/v1/messages \\
  -H "Authorization: Bearer {token}" \\
  -d conversation_id=xgQQXg3hrtjh7AvZ \\
  -d limit=10`}
            </CodeBlock>

            <CodeBlock title="Response">
              {`{
  "has_more": false,
  "data": [
    {
      "id": "SIuAFUNKdSYHZF2w",
      "conversation_id": "xgQQXg3hrtjh7AvZ",
      "message": "It's a nice night for a neck injury.",
      "reactions": [],
      "attachments": [],
      "read_at": 705103200,
      "created_at": 692233200
    }
  ]
}`}
            </CodeBlock>
          </Col>
        </Row>

        <hr />

        <Heading level={2} id="send-a-message" tag="POST" label="/v1/messages">
          Send a message
        </Heading>

        <Row>
          <Col>
            <p>
              This endpoint allows you to send a new message to one of your
              conversations.
            </p>

            <h3>Required attributes</h3>

            <Properties>
              <Property name="conversation_id" type="string">
                Unique identifier for the conversation the message belongs to.
              </Property>
              <Property name="message" type="string">
                The message content.
              </Property>
            </Properties>

            <h3>Optional attributes</h3>

            <Properties>
              <Property name="attachments" type="array">
                An array of attachment objects associated with the message.
              </Property>
            </Properties>
          </Col>
          <Col sticky>
            <CodeBlock title="Request" tag="POST" label="/v1/messages">
              {`curl https://api.protocol.chat/v1/messages \\
  -H "Authorization: Bearer {token}" \\
  -d conversation_id="xgQQXg3hrtjh7AvZ" \\
  -d message="You're what the French call 'les incompetents.'"`}
            </CodeBlock>

            <CodeBlock title="Response">
              {`{
  "id": "gWqY86BMFRiH5o11",
  "conversation_id": "xgQQXg3hrtjh7AvZ",
  "message": "You're what the French call 'les incompetents.'",
  "reactions": [],
  "attachments": [],
  "read_at": null,
  "created_at": 692233200
}`}
            </CodeBlock>
          </Col>
        </Row>

        <hr />

        <Heading
          level={2}
          id="retrieve-a-message"
          tag="GET"
          label="/v1/messages/:id"
        >
          Retrieve a message
        </Heading>

        <Row>
          <Col>
            <p>
              This endpoint allows you to retrieve a message by providing the
              message id.
            </p>
          </Col>
          <Col sticky>
            <CodeBlock
              title="Request"
              tag="GET"
              label="/v1/messages/SIuAFUNKdSYHZF2w"
            >
              {`curl https://api.protocol.chat/v1/messages/SIuAFUNKdSYHZF2w \\
  -H "Authorization: Bearer {token}"`}
            </CodeBlock>
          </Col>
        </Row>

        <hr />

        <Heading
          level={2}
          id="update-a-message"
          tag="PUT"
          label="/v1/messages/:id"
        >
          Update a message
        </Heading>

        <Row>
          <Col>
            <p>
              This endpoint allows you to perform an update on a message.
              Examples of updates are adding a reaction, editing the message, or
              adding an attachment.
            </p>

            <h3>Optional attributes</h3>

            <Properties>
              <Property name="message" type="string">
                The message content.
              </Property>
              <Property name="reactions" type="array">
                An array of reaction objects associated with the message.
              </Property>
              <Property name="attachments" type="array">
                An array of attachment objects associated with the message.
              </Property>
            </Properties>
          </Col>
          <Col sticky>
            <CodeBlock
              title="Request"
              tag="PUT"
              label="/v1/messages/SIuAFUNKdSYHZF2w"
            >
              {`curl -X PUT https://api.protocol.chat/v1/messages/SIuAFUNKdSYHZF2w \\
  -H "Authorization: Bearer {token}" \\
  -d reactions[red_angry_face][]="KateMcCallister"`}
            </CodeBlock>
          </Col>
        </Row>

        <hr />

        <Heading
          level={2}
          id="delete-a-message"
          tag="DELETE"
          label="/v1/messages/:id"
        >
          Delete a message
        </Heading>

        <Row>
          <Col>
            <p>
              This endpoint allows you to delete messages from your
              conversations. Note: This will permanently delete the message.
            </p>
          </Col>
          <Col sticky>
            <CodeBlock
              title="Request"
              tag="DELETE"
              label="/v1/messages/SIuAFUNKdSYHZF2w"
            >
              {`curl -X DELETE https://api.protocol.chat/v1/messages/SIuAFUNKdSYHZF2w \\
  -H "Authorization: Bearer {token}"`}
            </CodeBlock>
          </Col>
        </Row>
      </Prose>
      <footer className="mx-auto mt-16 w-full max-w-2xl lg:max-w-5xl">
        <Feedback />
      </footer>
    </article>
  );
}
