import { render, screen } from "@testing-library/react";
import { AttendantFrequencyChart } from "../AttendantFrequencyChart";

describe("AttendantFrequencyChart", () => {
  it("renders loading placeholder", () => {
    const { container } = render(
      <AttendantFrequencyChart frequency={undefined} isLoading />,
    );
    expect(
      container.querySelector(".animate-spin-border-success-shimmering"),
    ).toBeTruthy();
  });

  it("shows empty state when no data", () => {
    render(<AttendantFrequencyChart frequency={[]} isLoading={false} />);
    expect(screen.getByText("No orders for this period")).toBeInTheDocument();
  });

  it("renders the chart card when data present", () => {
    render(
      <AttendantFrequencyChart
        frequency={[
          { name: "Maria Cruz", count: 3 },
          { name: "Unassigned", count: 1 },
        ]}
        isLoading={false}
      />,
    );
    expect(screen.getByText("Provider Frequency")).toBeInTheDocument();
  });
});
