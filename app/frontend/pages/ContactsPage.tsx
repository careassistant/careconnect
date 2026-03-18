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

export function ContactsPage() {
  return (
    <article className="flex h-full flex-col pt-16 pb-10">
      <Prose className="flex-auto">
        <h1>Contacts</h1>

        <p className="lead">
          As the name suggests, contacts are a core part of Protocol — the very
          reason Protocol exists is so you can have secure conversations with
          your contacts. On this page, we&apos;ll dive into the different
          contact endpoints you can use to manage contacts programmatically.
        </p>

        <Heading level={2} id="the-contact-model">
          The contact model
        </Heading>

        <Properties>
          <Property name="id" type="string">
            Unique identifier for the contact.
          </Property>
          <Property name="username" type="string">
            The username for the contact.
          </Property>
          <Property name="phone_number" type="string">
            The phone number for the contact.
          </Property>
          <Property name="avatar_url" type="string">
            The avatar image URL for the contact.
          </Property>
          <Property name="conversation_id" type="string">
            Unique identifier for the conversation associated with the contact.
          </Property>
          <Property name="created_at" type="timestamp">
            Timestamp of when the contact was created.
          </Property>
        </Properties>

        <hr />

        <Heading
          level={2}
          id="list-all-contacts"
          tag="GET"
          label="/v1/contacts"
        >
          List all contacts
        </Heading>

        <Row>
          <Col>
            <p>
              This endpoint allows you to retrieve a paginated list of all your
              contacts. By default, a maximum of ten contacts are shown per
              page.
            </p>

            <h3>Optional attributes</h3>

            <Properties>
              <Property name="limit" type="integer">
                Limit the number of contacts returned.
              </Property>
            </Properties>
          </Col>
          <Col sticky>
            <CodeBlock title="Request" tag="GET" label="/v1/contacts">
              {`curl -G https://api.protocol.chat/v1/contacts \\
  -H "Authorization: Bearer {token}" \\
  -d limit=10`}
            </CodeBlock>

            <CodeBlock title="Response">
              {`{
  "has_more": false,
  "data": [
    {
      "id": "WAz8eIbvDR60rouK",
      "username": "KevinMcCallister",
      "phone_number": "1-800-759-3000",
      "avatar_url": "https://assets.protocol.chat/avatars/kevin.jpg",
      "created_at": 692233200
    }
  ]
}`}
            </CodeBlock>
          </Col>
        </Row>

        <hr />

        <Heading
          level={2}
          id="create-a-contact"
          tag="POST"
          label="/v1/contacts"
        >
          Create a contact
        </Heading>

        <Row>
          <Col>
            <p>
              This endpoint allows you to add a new contact to your contact
              list.
            </p>

            <h3>Required attributes</h3>

            <Properties>
              <Property name="username" type="string">
                The username for the contact.
              </Property>
              <Property name="phone_number" type="string">
                The phone number for the contact.
              </Property>
            </Properties>
          </Col>
          <Col sticky>
            <CodeBlock title="Request" tag="POST" label="/v1/contacts">
              {`curl https://api.protocol.chat/v1/contacts \\
  -H "Authorization: Bearer {token}" \\
  -d username="FrankMcCallister" \\
  -d phone_number="1-800-759-3000"`}
            </CodeBlock>

            <CodeBlock title="Response">
              {`{
  "id": "hSIhXBhNe8X1d8Et",
  "username": "FrankMcCallister",
  "phone_number": "1-800-759-3000",
  "avatar_url": null,
  "created_at": 692233200
}`}
            </CodeBlock>
          </Col>
        </Row>

        <hr />

        <Heading
          level={2}
          id="retrieve-a-contact"
          tag="GET"
          label="/v1/contacts/:id"
        >
          Retrieve a contact
        </Heading>

        <Row>
          <Col>
            <p>
              This endpoint allows you to retrieve a contact by providing their
              Protocol id.
            </p>
          </Col>
          <Col sticky>
            <CodeBlock
              title="Request"
              tag="GET"
              label="/v1/contacts/WAz8eIbvDR60rouK"
            >
              {`curl https://api.protocol.chat/v1/contacts/WAz8eIbvDR60rouK \\
  -H "Authorization: Bearer {token}"`}
            </CodeBlock>
          </Col>
        </Row>

        <hr />

        <Heading
          level={2}
          id="update-a-contact"
          tag="PUT"
          label="/v1/contacts/:id"
        >
          Update a contact
        </Heading>

        <Row>
          <Col>
            <p>This endpoint allows you to perform an update on a contact.</p>

            <h3>Optional attributes</h3>

            <Properties>
              <Property name="username" type="string">
                The new username for the contact.
              </Property>
              <Property name="phone_number" type="string">
                The new phone number for the contact.
              </Property>
              <Property name="avatar_url" type="string">
                The new avatar image URL for the contact.
              </Property>
            </Properties>
          </Col>
          <Col sticky>
            <CodeBlock
              title="Request"
              tag="PUT"
              label="/v1/contacts/WAz8eIbvDR60rouK"
            >
              {`curl -X PUT https://api.protocol.chat/v1/contacts/WAz8eIbvDR60rouK \\
  -H "Authorization: Bearer {token}" \\
  -d avatar_url="https://assets.protocol.chat/avatars/kevin.jpg"`}
            </CodeBlock>
          </Col>
        </Row>

        <hr />

        <Heading
          level={2}
          id="delete-a-contact"
          tag="DELETE"
          label="/v1/contacts/:id"
        >
          Delete a contact
        </Heading>

        <Row>
          <Col>
            <p>
              This endpoint allows you to delete contacts from your contact
              list.
            </p>
          </Col>
          <Col sticky>
            <CodeBlock
              title="Request"
              tag="DELETE"
              label="/v1/contacts/WAz8eIbvDR60rouK"
            >
              {`curl -X DELETE https://api.protocol.chat/v1/contacts/WAz8eIbvDR60rouK \\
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
