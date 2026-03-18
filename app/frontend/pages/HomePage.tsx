import { Guides } from "@/components/Guides";
import { Resources } from "@/components/Resources";
import { HeroPattern } from "@/components/HeroPattern";
import { Button } from "@/components/Button";

export function HomePage() {
  return (
    <>
      <HeroPattern />

      <article className="flex h-full flex-col pt-16 pb-10">
        <div className="prose dark:prose-invert flex-auto">
          <div className="[html_:where(&>*)]:mx-auto [html_:where(&>*)]:max-w-2xl lg:[html_:where(&>*)]:mx-[calc(50%-min(50%,var(--container-lg)))] lg:[html_:where(&>*)]:max-w-3xl">
            <div>
              <h1>API Documentation</h1>

              <p className="lead">
                Use the Protocol API to access contacts, conversations, group
                messages, and more and seamlessly integrate your product into the
                workflows of dozens of devoted Protocol users.
              </p>

              <div className="not-prose mt-6 mb-16 flex gap-3">
                <Button to="/quickstart" arrow="right">
                  Quickstart
                </Button>
                <Button to="/sdks" variant="outline">
                  Explore SDKs
                </Button>
              </div>

              <h2 id="getting-started" className="scroll-mt-24 anchor-false">
                Getting started
              </h2>

              <p className="lead">
                To get started, create a new application in your{" "}
                <a href="#">developer settings</a>, then read about how to make
                requests for the resources you need to access using our HTTP APIs
                or dedicated client SDKs. When your integration is ready to go
                live, publish it to our <a href="#">integrations directory</a> to
                reach the Protocol community.
              </p>

              <div className="not-prose">
                <Button to="/sdks" variant="text" arrow="right">
                  Get your API key
                </Button>
              </div>
            </div>
          </div>
        </div>

        <Guides />
        <Resources />
      </article>
    </>
  );
}
