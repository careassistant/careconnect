import { render, screen } from "@testing-library/react";
import { AnalyticsChart } from "../AnalyticsChart";

jest.mock("recharts", () => {
  const React = require("react");
  const names = [
    "BarChart",
    "Bar",
    "LineChart",
    "Line",
    "XAxis",
    "YAxis",
    "Tooltip",
    "Legend",
    "ResponsiveContainer",
  ];
  return Object.fromEntries(
    names.map((n) => [
      n,
      ({ children, dataKey }) => (
        <div data-testid={n} data-key={dataKey}>
          {children}
        </div>
      ),
    ]),
  );
});

const barChart = {
  type: "bar",
  title: "Orders by status",
  x_key: "x",
  series: ["Orders"],
  rows: [
    { x: "draft", Orders: 1, Orders__display: "1" },
    { x: "completed", Orders: 2, Orders__display: "2" },
  ],
};

describe("AnalyticsChart", () => {
  it("renders a bar chart with a Bar per series", () => {
    render(<AnalyticsChart chart={barChart} />);

    expect(screen.getByText("Orders by status")).toBeInTheDocument();
    expect(screen.getByTestId("BarChart")).toBeInTheDocument();
    const bars = screen.getAllByTestId("Bar");
    expect(bars).toHaveLength(1);
    expect(bars[0]).toHaveAttribute("data-key", "Orders");
  });

  it("renders a line per series for a two-range comparison", () => {
    render(
      <AnalyticsChart
        chart={{
          type: "line",
          title: "This week vs last",
          x_key: "x",
          series: ["This week", "Last week"],
          rows: [{ x: "Mon", "This week": 3, "Last week": 1 }],
        }}
      />,
    );

    expect(screen.getByTestId("LineChart")).toBeInTheDocument();
    expect(screen.getAllByTestId("Line")).toHaveLength(2);
  });

  it("renders nothing when rows are empty", () => {
    const { container } = render(
      <AnalyticsChart chart={{ ...barChart, rows: [] }} />,
    );
    expect(container).toBeEmptyDOMElement();
  });

  it("renders nothing when chart is missing", () => {
    const { container } = render(<AnalyticsChart chart={null} />);
    expect(container).toBeEmptyDOMElement();
  });
});
