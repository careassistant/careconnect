import { render, screen } from "@testing-library/react";
import { CustomerSessionChart } from "../CustomerSessionChart";

describe("CustomerSessionChart", () => {
  it("shows a loading placeholder while loading", () => {
    render(<CustomerSessionChart weeks={undefined} isLoading={true} />);
    expect(screen.queryByText(/no past sessions/i)).not.toBeInTheDocument();
  });

  it("shows an empty state when there are no sessions", () => {
    const weeks = Array.from({ length: 12 }, (_, i) => ({
      week_start: `2026-01-${i + 1}`,
      count: 0,
    }));
    render(<CustomerSessionChart weeks={weeks} isLoading={false} />);
    expect(screen.getByText(/no past sessions yet/i)).toBeInTheDocument();
  });

  it("renders the chart heading when there are sessions", () => {
    const weeks = [
      { week_start: "2026-01-01", count: 2 },
      { week_start: "2026-01-08", count: 0 },
    ];
    render(<CustomerSessionChart weeks={weeks} isLoading={false} />);
    expect(screen.getByText(/session frequency/i)).toBeInTheDocument();
  });
});
