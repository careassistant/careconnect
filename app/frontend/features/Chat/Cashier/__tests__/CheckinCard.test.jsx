import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { CheckinCard } from "../CheckinCard";

function renderCard(props = {}) {
  const defaults = { currency: "PHP", onCheckin: jest.fn() };
  return render(<CheckinCard {...defaults} {...props} />);
}

describe("CheckinCard", () => {
  beforeEach(() => jest.clearAllMocks());

  it("renders the start-your-day heading", () => {
    renderCard();
    expect(screen.getByText(/start your day/i)).toBeInTheDocument();
  });

  it("renders the float input", () => {
    renderCard();
    expect(screen.getByRole("spinbutton")).toBeInTheDocument();
  });

  it("renders the Open register button", () => {
    renderCard();
    expect(
      screen.getByRole("button", { name: /open register/i }),
    ).toBeInTheDocument();
  });

  it("does not render inside a dialog", () => {
    renderCard();
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
  });

  it("shows the currency in the label", () => {
    renderCard({ currency: "USD" });
    expect(screen.getByText(/opening.*USD/i)).toBeInTheDocument();
  });

  it("disables Open register when the float is empty", () => {
    renderCard();
    expect(
      screen.getByRole("button", { name: /open register/i }),
    ).toBeDisabled();
  });

  it("disables Open register for a negative float", async () => {
    const user = userEvent.setup();
    renderCard();
    await user.type(screen.getByRole("spinbutton"), "-50");
    expect(
      screen.getByRole("button", { name: /open register/i }),
    ).toBeDisabled();
  });

  it("enables Open register once a valid amount is entered", async () => {
    const user = userEvent.setup();
    renderCard();
    await user.type(screen.getByRole("spinbutton"), "500");
    expect(
      screen.getByRole("button", { name: /open register/i }),
    ).not.toBeDisabled();
  });

  it("accepts zero as a valid opening float", async () => {
    const onCheckin = jest.fn();
    const user = userEvent.setup();
    renderCard({ onCheckin });
    await user.type(screen.getByRole("spinbutton"), "0");
    await user.click(screen.getByRole("button", { name: /open register/i }));
    expect(onCheckin).toHaveBeenCalledWith(0);
  });

  it("calls onCheckin with the opening float converted to cents", async () => {
    const onCheckin = jest.fn();
    const user = userEvent.setup();
    renderCard({ onCheckin });
    await user.type(screen.getByRole("spinbutton"), "2000");
    await user.click(screen.getByRole("button", { name: /open register/i }));
    expect(onCheckin).toHaveBeenCalledWith(200000);
  });

  it("converts a decimal float to cents correctly", async () => {
    const onCheckin = jest.fn();
    const user = userEvent.setup();
    renderCard({ onCheckin });
    await user.type(screen.getByRole("spinbutton"), "12.50");
    await user.click(screen.getByRole("button", { name: /open register/i }));
    expect(onCheckin).toHaveBeenCalledWith(1250);
  });
});
