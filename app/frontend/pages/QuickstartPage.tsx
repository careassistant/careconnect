import { Button } from "@/components/Button";
import { Note } from "@/components/mdx";
import { Feedback } from "@/components/Feedback";
import { Prose } from "@/components/Prose";
import { Heading } from "@/components/Heading";
import { Guides } from "@/components/Guides";
import { Resources } from "@/components/Resources";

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

export function QuickstartPage() {
  return (
    <article className="flex h-full flex-col pt-16 pb-10">
      <Prose className="flex-auto">
        <h1>Quickstart</h1>

        <p className="lead">
          This guide will get you all set up and ready to use the Protocol API.
          We&apos;ll cover how to get started using one of our API clients and
          how to make your first API request.
        </p>

        <Note>
          Before you can make requests to the Protocol API, you will need to
          grab your API key from your dashboard. You find it under{" "}
          <a href="#">Settings &raquo; API</a>.
        </Note>

        <Heading level={2} id="choose-your-client">
          Choose your client
        </Heading>

        <p>
          Before making your first API request, you need to pick which API
          client you will use. In addition to cURL HTTP requests, Protocol
          offers clients for JavaScript, Python, and PHP.
        </p>

        <CodeBlock title="Install">
          {`# Install the Protocol JavaScript SDK
npm install @example/protocol-api --save`}
        </CodeBlock>

        <div className="not-prose">
          <Button to="/sdks" variant="text" arrow="right">
            Check out our list of first-party SDKs
          </Button>
        </div>

        <Heading level={2} id="making-your-first-api-request">
          Making your first API request
        </Heading>

        <p>
          After picking your preferred client, you are ready to make your first
          call to the Protocol API. Below, you can see how to send a GET request
          to the Conversations endpoint to get a list of all your conversations.
        </p>

        <CodeBlock title="Request — GET /v1/conversations">
          {`curl -G https://api.protocol.chat/v1/conversations \\
  -H "Authorization: Bearer {token}" \\
  -d limit=10`}
        </CodeBlock>

        <div className="not-prose">
          <Button to="/conversations" variant="text" arrow="right">
            Read the docs for the Conversations endpoint
          </Button>
        </div>

        <Heading level={2} id="whats-next">
          What&apos;s next?
        </Heading>

        <ul>
          <li>
            <a href="#">Grab your API key from the Protocol dashboard</a>
          </li>
          <li>
            <a href="/conversations">Check out the Conversations endpoint</a>
          </li>
          <li>
            <a href="/errors">
              Learn about the different error messages in Protocol
            </a>
          </li>
        </ul>
      </Prose>
      <Guides />
      <Resources />
      <footer className="mx-auto mt-16 w-full max-w-2xl lg:max-w-5xl">
        <Feedback />
      </footer>
    </article>
  );
}
