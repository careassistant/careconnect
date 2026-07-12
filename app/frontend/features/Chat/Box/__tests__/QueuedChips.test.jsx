import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { QueuedChips } from "../QueuedChips";

describe("QueuedChips", () => {
  it("renders nothing when there are no lines", () => {
    const { container } = render(<QueuedChips lines={[]} onRemove={jest.fn()} />);
    expect(container).toBeEmptyDOMElement();
  });

  it("renders one chip per line", () => {
    render(
      <QueuedChips
        lines={["start new customer jerry", "attendance: Alice is late"]}
        onRemove={jest.fn()}
      />,
    );
    expect(screen.getByText("start new customer jerry")).toBeInTheDocument();
    expect(screen.getByText("attendance: Alice is late")).toBeInTheDocument();
  });

  it("calls onRemove with the entry's index when its remove button is clicked", async () => {
    const onRemove = jest.fn();
    const user = userEvent.setup();
    render(
      <QueuedChips
        lines={["line one", "line two"]}
        onRemove={onRemove}
      />,
    );

    await user.click(screen.getByRole("button", { name: /remove queued line 2/i }));

    expect(onRemove).toHaveBeenCalledWith(1);
  });
});
