import { Button } from "@/components/Button";

export function Conversation() {
  return (
    <div>
      <h1>Conversation</h1>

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
  );
}
