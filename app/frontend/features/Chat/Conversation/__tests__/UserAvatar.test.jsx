import { render, screen } from "@testing-library/react";
import { UserAvatar } from "../UserAvatar";

describe("UserAvatar", () => {
  it("renders the user initials", () => {
    render(<UserAvatar />);
    expect(screen.getByText("JD")).toBeInTheDocument();
  });

  it("renders a rounded avatar element", () => {
    const { container } = render(<UserAvatar />);
    const avatar = container.firstChild;
    expect(avatar).toHaveClass("rounded-full");
  });
});
