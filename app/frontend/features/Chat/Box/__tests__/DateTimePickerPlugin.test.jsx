import { act, render, screen, fireEvent, waitFor } from "@testing-library/react";
import { List } from "immutable";
import { mockEditor } from "@lexical/react/LexicalComposerContext";
import { DateTimePickerPlugin } from "../DateTimePickerPlugin";
import { useCareApp } from "@/features/Chat/CareAppContext";
import { useAvailableSlots } from "../useAvailableSlots";

jest.mock("@/features/Chat/CareAppContext", () => ({
  useCareApp: jest.fn(),
  filterCustomersByBookings: jest.requireActual("@/features/Chat/CareAppContext").filterCustomersByBookings,
}));
jest.mock("../useAvailableSlots", () => ({ useAvailableSlots: jest.fn() }));
jest.mock("../suggestionUtils", () => ({ selectSuggestion: jest.fn() }));

const { selectSuggestion } = require("../suggestionUtils");

function seedText(text) {
  const { $getRoot } = require("lexical");
  $getRoot.mockReturnValue({ getTextContent: jest.fn(() => text), clear: jest.fn(), append: jest.fn() });
}

function flushUpdateListeners() {
  mockEditor.updateListeners.forEach((l) => {
    act(() => l({ editorState: { read: (fn) => fn() } }));
  });
}

function pressBackspace() {
  const handler = mockEditor.registeredCommands.get("KEY_BACKSPACE_COMMAND");
  let result;
  act(() => {
    result = handler?.({ preventDefault: jest.fn() });
  });
  return result;
}

describe("DateTimePickerPlugin", () => {
  beforeEach(() => {
    jest.clearAllMocks();
    useCareApp.mockReturnValue({ customers: new List([]) });
    useAvailableSlots.mockReturnValue({ data: { slots: [] }, isLoading: false });
    seedText("");
  });

  it("renders nothing when no date/time slot is active", () => {
    seedText("show customers");
    const { container } = render(<DateTimePickerPlugin />);
    flushUpdateListeners();
    expect(container.querySelector('[aria-label="Pick a date and time"]')).toBeNull();
  });

  it("renders the ghost hotspot when the book_appointment date & time slot is empty", () => {
    seedText("book Carl #C1 with Alice #P1 for ");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();
    expect(screen.getByLabelText("Pick a date and time")).toBeInTheDocument();
  });

  it("renders a chip when the date & time slot is already filled", () => {
    seedText("book Carl #C1 with Alice #P1 for 2026-07-15T14:00:00");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();
    expect(screen.getByText(/Jul 15/)).toBeInTheDocument();
  });

  it("resolves the provider code from #P text for book_appointment", async () => {
    seedText("book Carl #C1 with Alice #P1 for ");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();

    // The picker auto-opens as soon as the ghost slot is reached (no click needed).
    await waitFor(() => expect(useAvailableSlots).toHaveBeenCalledWith("P1", expect.any(String)));
  });

  it("resolves the provider code via tentativeBookingProviderCodes for reschedule_booking", async () => {
    useCareApp.mockReturnValue({
      customers: new List([
        { id: "C1", name: "Carl", bookings: [{ queue_status: "Tentative", queue_id: "Q1", pro_code: "P9" }] },
      ]),
    });
    seedText("reschedule booking Carl #Q1 (Jul 15) to ");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();

    // The picker auto-opens as soon as the ghost slot is reached (no click needed).
    await waitFor(() => expect(useAvailableSlots).toHaveBeenCalledWith("P9", expect.any(String)));
  });

  it("writes the confirmed slot back as plain text via selectSuggestion, without needing a click to open the picker", async () => {
    // A slot 2 days out at a fixed hour — computed relative to "now" (not a
    // hardcoded date) so this test doesn't rot once the real date passes it;
    // the panel filters returned slots to ones after "now".
    const dayjs = require("dayjs");
    const futureSlotISO = dayjs().add(2, "day").hour(14).minute(0).second(0).format("YYYY-MM-DDTHH:mm:ss");
    useAvailableSlots.mockReturnValue({
      data: { slots: [futureSlotISO] },
      isLoading: false,
    });
    seedText("book Carl #C1 with Alice #P1 for ");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();

    fireEvent.click(await screen.findByText("2:00 PM"));

    expect(selectSuggestion).toHaveBeenCalledWith(
      mockEditor,
      `book Carl #C1 with Alice #P1 for ${futureSlotISO}`,
    );
  });

  it("strips the backend's UTC offset instead of reinterpreting it through the browser's local timezone", async () => {
    // Same "2 days out, fixed hour" pattern as the plain-slot test above, but this
    // slot carries an explicit, non-zero UTC offset the way the real backend does
    // (candidate.iso8601). dayjs has no tz plugin loaded, so dayjs(iso) would
    // reinterpret "+08:00" through the test runner's local timezone rather than
    // preserving the business-local wall clock digits. This must pass no matter
    // what TZ the runner happens to be in — that's the whole point of the test.
    const dayjs = require("dayjs");
    const naiveFutureSlot = dayjs().add(2, "day").hour(14).minute(0).second(0).format("YYYY-MM-DDTHH:mm:ss");
    const offsetSlotISO = `${naiveFutureSlot}+08:00`;
    useAvailableSlots.mockReturnValue({
      data: { slots: [offsetSlotISO] },
      isLoading: false,
    });
    seedText("book Carl #C1 with Alice #P1 for ");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();

    fireEvent.click(await screen.findByText("2:00 PM"));

    expect(selectSuggestion).toHaveBeenCalledWith(
      mockEditor,
      `book Carl #C1 with Alice #P1 for ${naiveFutureSlot}`,
    );
  });

  it("stays open on the calendar view after zooming out to pick a date", async () => {
    seedText("book Carl #C1 with Alice #P1 for ");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();

    fireEvent.click(await screen.findByText("zoom out to pick a date ↓"));

    expect(screen.getByText("Pick a date")).toBeInTheDocument();
    expect(screen.getByText("zoom in to today's times")).toBeInTheDocument();
  });

  it("select-then-delete: first backspace sets pending-delete without changing text", () => {
    seedText("book Carl #C1 with Alice #P1 for 2026-07-15T14:00:00");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();

    const result = pressBackspace();

    expect(result).toBe(true);
    expect(selectSuggestion).not.toHaveBeenCalled();
    expect(screen.getByText(/Jul 15/).className).toMatch(/red/);
  });

  it("select-then-delete: second backspace removes the chip via selectSuggestion", () => {
    seedText("book Carl #C1 with Alice #P1 for 2026-07-15T14:00:00");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();

    pressBackspace();
    pressBackspace();

    expect(selectSuggestion).toHaveBeenCalledWith(mockEditor, "book Carl #C1 with Alice #P1 for ");
  });

  it("does not register a backspace handler when the slot isn't a filled chip", () => {
    seedText("book Carl #C1 with Alice #P1 for ");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();

    const result = pressBackspace();

    expect(result).toBeUndefined();
  });
});
