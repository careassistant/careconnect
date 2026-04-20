import { render, screen } from "@testing-library/react";
import { AnalyticsPanel } from "../index";

describe("AnalyticsPanel", () => {
  it("shows 'Analytics' title in the header", () => {
    render(<AnalyticsPanel />);
    expect(screen.getByText("Analytics")).toBeInTheDocument();
  });

  it("shows the Coming soon message", () => {
    render(<AnalyticsPanel />);
    expect(screen.getByText(/coming soon/i)).toBeInTheDocument();
  });

  it("mentions revenue, queue wait times, and session throughput", () => {
    render(<AnalyticsPanel />);
    expect(screen.getByText(/revenue/i)).toBeInTheDocument();
    expect(screen.getByText(/wait times/i)).toBeInTheDocument();
    expect(screen.getByText(/throughput/i)).toBeInTheDocument();
  });
});
