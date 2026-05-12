import { render, screen } from "@testing-library/react";
import { Header } from "../Header";

describe("Header", () => {
  it("renders the assistant name", () => {
    render(<Header />);
    expect(screen.getByText("Care Connect Assistant")).toBeInTheDocument();
  });

  it("shows online status", () => {
    render(<Header />);
    expect(screen.getByText("Online")).toBeInTheDocument();
  });
});
