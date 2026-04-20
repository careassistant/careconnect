import { render, screen } from "@testing-library/react";
import { AIAvatar } from "../AIAvatar";

describe("AIAvatar", () => {
  it("renders the AI label", () => {
    render(<AIAvatar />);
    expect(screen.getByText("AI")).toBeInTheDocument();
  });

  it("renders a rounded avatar element", () => {
    const { container } = render(<AIAvatar />);
    const avatar = container.firstChild;
    expect(avatar).toHaveClass("rounded-full");
  });
});
