import { render, screen } from "@testing-library/react";
import { DeltaBadge } from "../DeltaBadge";

describe("DeltaBadge", () => {
  it("renders ↑ in green for positive values", () => {
    render(<DeltaBadge value={25.0} />);
    const el = screen.getByText("↑ 25%");
    expect(el).toHaveClass("text-green-600");
  });

  it("renders ↓ in red for negative values", () => {
    render(<DeltaBadge value={-10.5} />);
    const el = screen.getByText("↓ 10.5%");
    expect(el).toHaveClass("text-red-600");
  });

  it("renders – in grey for null", () => {
    render(<DeltaBadge value={null} />);
    const el = screen.getByText("–");
    expect(el).toHaveClass("text-zinc-400");
  });

  it("renders – 0% in grey for zero", () => {
    render(<DeltaBadge value={0} />);
    const el = screen.getByText("– 0%");
    expect(el).toHaveClass("text-zinc-400");
  });
});
