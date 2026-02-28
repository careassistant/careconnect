import { Button } from "@/components/Button";
import { Feedback } from "@/components/Feedback";
import { Prose } from "@/components/Prose";
import { Heading } from "@/components/Heading";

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

export function AuthenticationPage() {
  return (
    <article className="flex h-full flex-col pt-16 pb-10">
      <Prose className="flex-auto">
        <h1>Authentication</h1>

        <p className="lead">
          You&apos;ll need to authenticate your requests to access any of the
          endpoints in the Protocol API. In this guide, we&apos;ll look at how
          authentication works. Protocol offers two ways to authenticate your
          API requests: Basic authentication and OAuth2 with a token — OAuth2 is
          the recommended way.
        </p>

        <Heading level={2} id="basic-authentication">
          Basic authentication
        </Heading>

        <p>
          With basic authentication, you use your username and password to
          authenticate your HTTP requests. Unless you have a very good reason,
          you probably shouldn&apos;t use basic auth. Here&apos;s how to
          authenticate using cURL:
        </p>

        <CodeBlock title="Example request with basic auth">
          {`curl https://api.protocol.chat/v1/conversations \\
  -u username:password`}
        </CodeBlock>

        <p>Please don&apos;t commit your Protocol password to GitHub!</p>

        <Heading level={2} id="oauth2-with-bearer-token">
          OAuth2 with bearer token
        </Heading>

        <p>
          The recommended way to authenticate with the Protocol API is by using
          OAuth2. When establishing a connection using OAuth2, you will need
          your access token — you will find it in the{" "}
          <a href="#">Protocol dashboard</a> under API settings. Here&apos;s how
          to add the token to the request header using cURL:
        </p>

        <CodeBlock title="Example request with bearer token">
          {`curl https://api.protocol.chat/v1/conversations \\
  -H "Authorization: Bearer {token}"`}
        </CodeBlock>

        <p>
          Always keep your token safe and reset it if you suspect it has been
          compromised.
        </p>

        <Heading level={2} id="using-an-sdk">
          Using an SDK
        </Heading>

        <p>
          If you use one of our official SDKs, you won&apos;t have to worry
          about any of the above — fetch your access token from the{" "}
          <a href="#">Protocol dashboard</a> under API settings, and the client
          library will take care of the rest. All the client libraries use
          OAuth2 behind the scenes.
        </p>

        <div className="not-prose">
          <Button to="/sdks" variant="text" arrow="right">
            Check out our list of first-party SDKs
          </Button>
        </div>
      </Prose>
      <footer className="mx-auto mt-16 w-full max-w-2xl lg:max-w-5xl">
        <Feedback />
      </footer>
    </article>
  );
}
