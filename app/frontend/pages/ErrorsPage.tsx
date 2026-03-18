import { Feedback } from "@/components/Feedback";
import { Prose } from "@/components/Prose";
import { Heading } from "@/components/Heading";
import { Properties, Property } from "@/components/mdx";

export function ErrorsPage() {
  return (
    <article className="flex h-full flex-col pt-16 pb-10">
      <Prose className="flex-auto">
        <h1>Errors</h1>

        <p className="lead">
          In this guide, we will talk about what happens when something goes
          wrong while you work with the API. Mistakes happen, and mostly they
          will be yours, not ours. Let&apos;s look at some status codes and
          error types you might encounter.
        </p>

        <p>
          You can tell if your request was successful by checking the status
          code when receiving an API response. If a response comes back
          unsuccessful, you can use the error type and error message to figure
          out what has gone wrong and do some rudimentary debugging before
          hitting the internet.
        </p>

        <Heading level={2} id="status-codes">
          Status codes
        </Heading>

        <p>
          Here is a list of the different categories of status codes returned by
          the Protocol API. Use these to understand if a request was successful.
        </p>

        <Properties>
          <Property name="2xx">
            A 2xx status code indicates a successful response.
          </Property>
          <Property name="4xx">
            A 4xx status code indicates a client error — you did something
            wrong.
          </Property>
          <Property name="5xx">
            A 5xx status code indicates a server error — we did something wrong.
          </Property>
        </Properties>

        <Heading level={2} id="error-types">
          Error types
        </Heading>

        <Properties>
          <Property name="api_error">
            This means that we made an error, which is highly unlikely.
          </Property>
          <Property name="invalid_request">
            This means that you made an error, which is slightly more likely.
          </Property>
          <Property name="authentication_error">
            This means that you did not provide valid credentials. Check your
            API key.
          </Property>
          <Property name="rate_limit_error">
            This means that you are making too many requests to the API. Slow
            down.
          </Property>
        </Properties>
      </Prose>
      <footer className="mx-auto mt-16 w-full max-w-2xl lg:max-w-5xl">
        <Feedback />
      </footer>
    </article>
  );
}
