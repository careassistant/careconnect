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

export function AttachmentsPage() {
  return (
    <article className="flex h-full flex-col pt-16 pb-10">
      <Prose className="flex-auto">
        <h1>Attachments</h1>

        <p className="lead">
          On this page, we&apos;ll look at the attachment model and the
          different attachment endpoints you can use to manage attachments in
          your messages programmatically.
        </p>

        <Heading level={2} id="the-attachment-model">
          The attachment model
        </Heading>

        <Properties>
          <Property name="id" type="string">
            Unique identifier for the attachment.
          </Property>
          <Property name="message_id" type="string">
            Unique identifier for the message the attachment belongs to.
          </Property>
          <Property name="filename" type="string">
            The filename of the attachment.
          </Property>
          <Property name="file_url" type="string">
            The URL of the attachment file.
          </Property>
          <Property name="file_type" type="string">
            The MIME type of the attachment.
          </Property>
          <Property name="file_size" type="integer">
            The size of the attachment in bytes.
          </Property>
          <Property name="created_at" type="timestamp">
            Timestamp of when the attachment was created.
          </Property>
        </Properties>

        <hr />

        <Heading
          level={2}
          id="list-all-attachments"
          tag="GET"
          label="/v1/attachments"
        >
          List all attachments
        </Heading>

        <Row>
          <Col>
            <p>Retrieve a paginated list of all your attachments.</p>
          </Col>
          <Col sticky>
            <CodeBlock title="Request" tag="GET" label="/v1/attachments">
              {`curl -G https://api.protocol.chat/v1/attachments \\
  -H "Authorization: Bearer {token}"`}
            </CodeBlock>
          </Col>
        </Row>

        <hr />

        <Heading
          level={2}
          id="create-an-attachment"
          tag="POST"
          label="/v1/attachments"
        >
          Create an attachment
        </Heading>

        <Row>
          <Col>
            <p>Upload a new attachment.</p>
            <h3>Required attributes</h3>
            <Properties>
              <Property name="file" type="binary">
                The binary file to upload.
              </Property>
            </Properties>
          </Col>
          <Col sticky>
            <CodeBlock title="Request" tag="POST" label="/v1/attachments">
              {`curl https://api.protocol.chat/v1/attachments \\
  -H "Authorization: Bearer {token}" \\
  -F file=@image.jpg`}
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
