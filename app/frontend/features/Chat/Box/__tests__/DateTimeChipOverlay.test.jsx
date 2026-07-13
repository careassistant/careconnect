import { render, screen } from "@testing-library/react";
import { Popover } from "@/components/catalyst/popover";
import { findActiveDateTimeSlot, DateTimeChipOverlay } from "../DateTimeChipOverlay";

describe("findActiveDateTimeSlot", () => {
  it("returns null when the line matches no date/time template", () => {
    expect(findActiveDateTimeSlot("queue customer Carl for Alice #P1")).toBeNull();
  });

  it("matches the book_appointment prefix and captures the tail", () => {
    const active = findActiveDateTimeSlot("book Carl #C1 with Alice #P1 for 2026-07-15T14:00:00");
    expect(active).not.toBeNull();
    expect(active.tail).toBe("2026-07-15T14:00:00");
    expect(active.config.slotName).toBe("date & time");
  });

  it("matches the reschedule_booking prefix and captures the tail", () => {
    const active = findActiveDateTimeSlot("reschedule booking Carl #Q1 (Jul 15) to 2026-07-16T09:00:00");
    expect(active).not.toBeNull();
    expect(active.tail).toBe("2026-07-16T09:00:00");
    expect(active.config.slotName).toBe("new date & time");
  });

  it("captures an empty tail when nothing has been typed yet", () => {
    const active = findActiveDateTimeSlot("book Carl #C1 with Alice #P1 for ");
    expect(active.tail).toBe("");
  });
});

describe("DateTimeChipOverlay", () => {
  const PREFIX = "book Carl #C1 with Alice #P1 for ";
  const bookActive = findActiveDateTimeSlot(`${PREFIX}2026-07-15T14:00:00`);

  it("renders nothing when there is no active slot", () => {
    const { container } = render(
      <DateTimeChipOverlay active={null} isChip={false} pendingDelete={false} spacerText="" />,
    );
    expect(container).toBeEmptyDOMElement();
  });

  it("renders the spacer text matching everything before the tail", () => {
    render(
      <Popover>
        <DateTimeChipOverlay active={bookActive} isChip pendingDelete={false} spacerText={PREFIX} />
      </Popover>,
    );
    // trim: false — PREFIX ends with a trailing space (the literal spacer
    // text up to the tail); dom-testing-library's default normalizer trims
    // node text before comparing but does not trim the query string, so an
    // exact match against trailing-whitespace text always fails without this.
    expect(screen.getByText(PREFIX, { exact: true, trim: false })).toBeInTheDocument();
  });

  it("renders a formatted chip label when isChip is true", () => {
    render(
      <Popover>
        <DateTimeChipOverlay active={bookActive} isChip pendingDelete={false} spacerText={PREFIX} />
      </Popover>,
    );
    expect(screen.getByRole("button")).toHaveTextContent("Jul 15");
  });

  it("reserves width matching the raw underlying text so the chip fully covers it", () => {
    // The chip's own label ("Jul 15, 2:00 PM") is usually shorter than the raw
    // ISO text underneath it in the real contentEditable ("2026-07-15T14:00:00"),
    // which previously let that raw text's tail peek out past the chip's right
    // edge. An invisible twin span reserving the tail's own width, with the
    // chip absolutely positioned to fill that exact box, is what fixes it.
    const { container } = render(
      <Popover>
        <DateTimeChipOverlay active={bookActive} isChip pendingDelete={false} spacerText={PREFIX} />
      </Popover>,
    );
    const reservedTailSpan = Array.from(container.querySelectorAll(".invisible")).find(
      (el) => el.textContent === bookActive.tail,
    );
    expect(reservedTailSpan).toBeDefined();
  });

  it("shows a red pending-delete treatment when pendingDelete is true", () => {
    render(
      <Popover>
        <DateTimeChipOverlay active={bookActive} isChip pendingDelete spacerText={PREFIX} />
      </Popover>,
    );
    expect(screen.getByRole("button").className).toMatch(/red/);
  });

  it("renders an unlabeled hotspot (no chip styling) when isChip is false", () => {
    const emptyActive = findActiveDateTimeSlot(PREFIX);
    render(
      <Popover>
        <DateTimeChipOverlay active={emptyActive} isChip={false} pendingDelete={false} spacerText={PREFIX} />
      </Popover>,
    );
    expect(screen.getByRole("button")).toHaveTextContent("");
  });
});
