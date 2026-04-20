import { render, screen } from "@testing-library/react";
import { MemoryRouter, Routes, Route } from "react-router-dom";
import { RailIcon } from "../RailIcon";

function DummyIcon(props) {
  return <svg data-testid="dummy" {...props} />;
}

function renderAt(path, { badge = 0 } = {}) {
  return render(
    <MemoryRouter initialEntries={[path]}>
      <Routes>
        <Route
          path="*"
          element={
            <RailIcon
              to="/queue"
              label="Queue"
              badge={badge}
              icon={<DummyIcon />}
            />
          }
        />
      </Routes>
    </MemoryRouter>,
  );
}

describe("RailIcon", () => {
  it("renders the icon", () => {
    renderAt("/");
    expect(screen.getByTestId("dummy")).toBeInTheDocument();
  });

  it("has the plain label as aria-label when badge is 0", () => {
    renderAt("/");
    expect(screen.getByRole("link", { name: "Queue" })).toBeInTheDocument();
  });

  it("appends badge count to aria-label when badge > 0", () => {
    renderAt("/", { badge: 3 });
    expect(screen.getByRole("link", { name: /queue, 3/i })).toBeInTheDocument();
  });

  it("renders a visible badge pill when badge > 0", () => {
    renderAt("/", { badge: 5 });
    expect(screen.getByText("5")).toBeInTheDocument();
  });

  it("caps badge display at 99+", () => {
    renderAt("/", { badge: 500 });
    expect(screen.getByText("99+")).toBeInTheDocument();
  });

  it("does not render a badge when count is 0", () => {
    renderAt("/");
    expect(screen.queryByText(/^\d+$/)).not.toBeInTheDocument();
  });

  it("sets aria-current=page when the path matches", () => {
    renderAt("/queue");
    expect(screen.getByRole("link")).toHaveAttribute("aria-current", "page");
  });

  it("does not set aria-current when the path does not match", () => {
    renderAt("/");
    expect(screen.getByRole("link")).not.toHaveAttribute("aria-current");
  });
});
