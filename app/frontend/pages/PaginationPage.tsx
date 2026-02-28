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

export function PaginationPage() {
  return (
    <article className="flex h-full flex-col pt-16 pb-10">
      <Prose className="flex-auto">
        <h1>Pagination</h1>

        <p className="lead">
          In this guide, we will look at how to work with paginated responses
          when querying the Protocol API. By default, all responses limit
          results to ten. However, you can go as high as 100 by adding a{" "}
          <code>limit</code> parameter to your requests. If you are using one of
          the official Protocol API client libraries, you don&apos;t need to
          worry about pagination, as it&apos;s all handled behind the scenes.
        </p>

        <Heading level={2} id="manual-pagination">
          Manual pagination
        </Heading>

        <p>
          If you are not using one of the official Protocol API client
          libraries, you will need to handle pagination manually. The Protocol
          API uses cursor-based pagination to make it possible to include
          real-time updates while ensuring that API pages don&apos;t shift as
          new results are added. To retrieve the next page, you must include the{" "}
          <code>starting_after</code> parameter.
        </p>

        <Heading level={2} id="request-parameters">
          Request parameters
        </Heading>

        <Properties>
          <Property name="limit" type="integer">
            Limit the number of items returned.
          </Property>
          <Property name="starting_after" type="string">
            The last ID on the page you were on. The next page starts after this
            cursor.
          </Property>
          <Property name="ending_before" type="string">
            The first ID on the page you were on. The previous page ends before
            this cursor.
          </Property>
        </Properties>

        <Heading level={2} id="response-properties">
          Response properties
        </Heading>

        <Properties>
          <Property name="has_more" type="boolean">
            Whether there are more pages after this one.
          </Property>
          <Property name="data" type="array">
            The list of objects on this page.
          </Property>
        </Properties>

        <CodeBlock title="Example paginated request">
          {`curl -G https://api.protocol.chat/v1/contacts \\
  -H "Authorization: Bearer {token}" \\
  -d starting_after="WAz8eIbvDR60rouK" \\
  -d limit=10`}
        </CodeBlock>
      </Prose>
      <footer className="mx-auto mt-16 w-full max-w-2xl lg:max-w-5xl">
        <Feedback />
      </footer>
    </article>
  );
}
