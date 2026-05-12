import { render, screen } from "@testing-library/react";
import { HoldStateContext } from "../HoldStateContext";
import { HoldProgressBar } from "../HoldProgressBar";

function renderBar(state) {
  return render(
    <HoldStateContext.Provider value={{ ...state, setHoldState: jest.fn() }}>
      <HoldProgressBar />
    </HoldStateContext.Provider>,
  );
}

describe("HoldProgressBar", () => {
  it("renders nothing when idle", () => {
    const { container } = renderBar({ active: "idle", progress: 0 });
    expect(container).toBeEmptyDOMElement();
  });

  it("renders a progressbar when submit is active", () => {
    renderBar({ active: "submit", progress: 0.5 });
    const bar = screen.getByRole("progressbar");
    expect(bar).toBeInTheDocument();
    expect(bar).toHaveAttribute("data-action", "submit");
    expect(bar).toHaveAttribute("aria-valuenow", "50");
  });

  it("renders a progressbar when clear is active", () => {
    renderBar({ active: "clear", progress: 0.3 });
    const bar = screen.getByRole("progressbar");
    expect(bar).toHaveAttribute("data-action", "clear");
    expect(bar).toHaveAttribute("aria-valuenow", "30");
  });

  it("rounds progress to the nearest integer percent for aria-valuenow", () => {
    renderBar({ active: "submit", progress: 0.836 });
    expect(screen.getByRole("progressbar")).toHaveAttribute(
      "aria-valuenow",
      "84",
    );
  });

  it("caps aria-valuenow at 100", () => {
    renderBar({ active: "submit", progress: 1.2 });
    expect(screen.getByRole("progressbar")).toHaveAttribute(
      "aria-valuenow",
      "100",
    );
  });
});
