import { render, screen } from "@testing-library/react";
import { PanelShell } from "../PanelShell";

describe("PanelShell", () => {
  it("renders the title in the header", () => {
    render(<PanelShell title="Queue">body</PanelShell>);
    expect(screen.getByText("Queue")).toBeInTheDocument();
  });

  it("renders the count when provided", () => {
    render(
      <PanelShell title="Queue" count={3}>
        body
      </PanelShell>,
    );
    expect(screen.getByText("3")).toBeInTheDocument();
  });

  it("omits the count when not provided", () => {
    render(<PanelShell title="Analytics">body</PanelShell>);
    expect(screen.queryByText(/\d+/)).not.toBeInTheDocument();
  });

  it("renders children in the body", () => {
    render(
      <PanelShell title="Queue">
        <div data-testid="kids">x</div>
      </PanelShell>,
    );
    expect(screen.getByTestId("kids")).toBeInTheDocument();
  });

  it("renders footer when provided", () => {
    render(
      <PanelShell title="Queue" footer={<div>FOOT</div>}>
        body
      </PanelShell>,
    );
    expect(screen.getByText("FOOT")).toBeInTheDocument();
  });

  it("does NOT render a close button (close lives in the rail)", () => {
    render(<PanelShell title="Queue">body</PanelShell>);
    expect(
      screen.queryByRole("button", { name: /close/i }),
    ).not.toBeInTheDocument();
  });
});
