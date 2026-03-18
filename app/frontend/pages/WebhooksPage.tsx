import ReactMarkdown from "react-markdown";
import remarkGfm from "remark-gfm";
import { Button } from "@/components/Button";
import { Feedback } from "@/components/Feedback";
import { Prose } from "@/components/Prose";
import { Heading } from "@/components/Heading";
import { Properties, Property } from "@/components/mdx";

function CodeBlock({ title, children }: { title?: string; children: string }) {
  return (
    <div className="my-6 overflow-hidden rounded-2xl bg-zinc-900 shadow-md dark:ring-1 dark:ring-white/10">
      {title && (
        <div className="flex min-h-12 items-center border-b border-zinc-700 bg-zinc-800 px-4 dark:border-zinc-800 dark:bg-transparent">
          <h3 className="text-xs font-semibold text-white">{title}</h3>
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

export function WebhooksPage() {
  return (
    <article className="flex h-full flex-col pt-16 pb-10">
      <Prose className="flex-auto">
        <h1>Webhooks</h1>

        <p className="lead">
          In this guide, we will look at how to register and consume webhooks to
          integrate your app with Protocol. With webhooks, your app can know
          when something happens in Protocol, such as someone sending a message
          or a contact being updated.
        </p>

        <Heading level={2} id="registering-webhooks">
          Registering webhooks
        </Heading>

        <p>
          To register a new webhook, you need to have a URL in your app that
          Protocol can call. You can configure a new webhook from the{" "}
          <a href="#">Protocol dashboard</a> under API settings. Give your
          webhook a name, pick the <a href="#event-types">events</a> you want to
          listen for, the URL that will be called, and save.
        </p>

        <Heading level={2} id="event-types">
          Event types
        </Heading>

        <ReactMarkdown remarkPlugins={[remarkGfm]}>
          {`| Field | Value |
|-------|-------|
| Customer Code | CJKRM |
| Name | Quinn Macejkovic Sr. |
| Mobile Number | +19495031502 |
| Email | macejkovic_sr_quinn@king.example |
| Birthday | July 20, 1997 |
| Creation Date | March 1, 2026 at 9:05 AM |
| Last Update | March 1, 2026 at 9:05 AM |`}
        </ReactMarkdown>

        <Properties>
          <Property name="contact.created">A new contact was created.</Property>
          <Property name="contact.updated">A contact was updated.</Property>
          <Property name="contact.deleted">A contact was deleted.</Property>
          <Property name="conversation.created">
            A new conversation was started.
          </Property>
          <Property name="message.created">A new message was sent.</Property>
        </Properties>

        <Heading level={2} id="payload-structure">
          Payload structure
        </Heading>

        <p>
          When an event occurs, Protocol will make a <code>POST</code> request
          to your webhook URL with the event payload as JSON:
        </p>

        <CodeBlock title="Webhook payload example">
          {`{
  "id": "evt_ABC123",
  "type": "message.created",
  "data": {
    "id": "SIuAFUNKdSYHZF2w",
    "conversation_id": "xgQQXg3hrtjh7AvZ",
    "message": "Hello, World!"
  }
}`}
        </CodeBlock>

        <div className="not-prose">
          <Button to="/conversations" variant="text" arrow="right">
            Read the docs for the Conversations endpoint
          </Button>
        </div>
      </Prose>
      <footer className="mx-auto mt-16 w-full max-w-2xl lg:max-w-5xl">
        <Feedback />
      </footer>
    </article>
  );
}
