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

export function GroupsPage() {
  return (
    <article className="flex h-full flex-col pt-16 pb-10">
      <Prose className="flex-auto">
        <h1>Groups</h1>

        <p className="lead">
          Groups are a way to send messages to multiple contacts at once. On
          this page, we&apos;ll look at the different group endpoints you can
          use to manage groups programmatically.
        </p>

        <Heading level={2} id="the-group-model">
          The group model
        </Heading>

        <Properties>
          <Property name="id" type="string">
            Unique identifier for the group.
          </Property>
          <Property name="name" type="string">
            The name for the group.
          </Property>
          <Property name="description" type="string">
            The description for the group.
          </Property>
          <Property name="avatar_url" type="string">
            The avatar image URL for the group.
          </Property>
          <Property name="contacts" type="array">
            An array of contact objects that are members of the group.
          </Property>
          <Property name="created_at" type="timestamp">
            Timestamp of when the group was created.
          </Property>
        </Properties>

        <hr />

        <Heading level={2} id="list-all-groups" tag="GET" label="/v1/groups">
          List all groups
        </Heading>

        <Row>
          <Col>
            <p>Retrieve a paginated list of all your groups.</p>
          </Col>
          <Col sticky>
            <CodeBlock title="Request" tag="GET" label="/v1/groups">
              {`curl -G https://api.protocol.chat/v1/groups \\
  -H "Authorization: Bearer {token}"`}
            </CodeBlock>
          </Col>
        </Row>

        <hr />

        <Heading level={2} id="create-a-group" tag="POST" label="/v1/groups">
          Create a group
        </Heading>

        <Row>
          <Col>
            <p>Create a new group of contacts.</p>
            <h3>Required attributes</h3>
            <Properties>
              <Property name="name" type="string">
                The name for the group.
              </Property>
              <Property name="contacts" type="array">
                An array of contact IDs to add to the group.
              </Property>
            </Properties>
          </Col>
          <Col sticky>
            <CodeBlock title="Request" tag="POST" label="/v1/groups">
              {`curl https://api.protocol.chat/v1/groups \\
  -H "Authorization: Bearer {token}" \\
  -d name="Protocol Nerds" \\
  -d contacts[]=WAz8eIbvDR60rouK`}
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
