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
  return (
    <div className="my-6 overflow-hidden rounded-2xl bg-zinc-900 shadow-md dark:ring-1 dark:ring-white/10">
      {(title || headerLabel) && (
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

export function ConversationsPage() {
  return (
    <article className="flex h-full flex-col pt-16 pb-10">
      <Prose className="flex-auto">
        <h1>Conversations</h1>

        <p className="lead">
          Conversations are an important part of Protocol — they are the
          containers for all the messages between you and your contacts. On this
          page, we&apos;ll dive into the different conversation endpoints you
          can use to manage conversations programmatically.
        </p>

        <Heading level={2} id="the-conversation-model">
          The conversation model
        </Heading>

        <Properties>
          <Property name="id" type="string">
            Unique identifier for the conversation.
          </Property>
          <Property name="contact" type="object">
            The contact object for the contact you are having the conversation
            with.
          </Property>
          <Property name="is_archived" type="boolean">
            Whether or not the conversation has been archived.
          </Property>
          <Property name="created_at" type="timestamp">
            Timestamp of when the conversation was created.
          </Property>
        </Properties>

        <hr />

        <Heading
          level={2}
          id="list-all-conversations"
          tag="GET"
          label="/v1/conversations"
        >
          List all conversations
        </Heading>

        <Row>
          <Col>
            <p>
              This endpoint allows you to retrieve a paginated list of all your
              conversations.
            </p>
          </Col>
          <Col sticky>
            <CodeBlock title="Request" tag="GET" label="/v1/conversations">
              {`curl -G https://api.protocol.chat/v1/conversations \\
  -H "Authorization: Bearer {token}" \\
  -d limit=10`}
            </CodeBlock>
          </Col>
        </Row>

        <hr />

        <Heading
          level={2}
          id="create-a-conversation"
          tag="POST"
          label="/v1/conversations"
        >
          Create a conversation
        </Heading>

        <Row>
          <Col>
            <p>Start a new conversation with a contact.</p>
            <h3>Required attributes</h3>
            <Properties>
              <Property name="contact_id" type="string">
                Unique identifier for the contact you are having the
                conversation with.
              </Property>
            </Properties>
          </Col>
          <Col sticky>
            <CodeBlock title="Request" tag="POST" label="/v1/conversations">
              {`curl https://api.protocol.chat/v1/conversations \\
  -H "Authorization: Bearer {token}" \\
  -d contact_id="WAz8eIbvDR60rouK"`}
            </CodeBlock>
          </Col>
        </Row>

        <hr />

        <Heading
          level={2}
          id="delete-a-conversation"
          tag="DELETE"
          label="/v1/conversations/:id"
        >
          Delete a conversation
        </Heading>

        <Row>
          <Col>
            <p>
              This endpoint allows you to delete your conversations in Protocol.
              Note: This will permanently delete the conversation and all its
              messages.
            </p>
          </Col>
          <Col sticky>
            <CodeBlock
              title="Request"
              tag="DELETE"
              label="/v1/conversations/xgQQXg3hrtjh7AvZ"
            >
              {`curl -X DELETE https://api.protocol.chat/v1/conversations/xgQQXg3hrtjh7AvZ \\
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
