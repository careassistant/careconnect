import { useEffect, useMemo, useRef, useState } from "react";
import clsx from "clsx";
import dayjs from "dayjs";
import { $getRoot, KEY_BACKSPACE_COMMAND, COMMAND_PRIORITY_HIGH } from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { Popover, PopoverPanel } from "@/components/catalyst/popover";
import { useCareApp, filterCustomersByBookings } from "@/features/Chat/CareAppContext";
import { findActiveDateTimeSlot, DateTimeChipOverlay } from "./DateTimeChipOverlay";
import { useAvailableSlots } from "./useAvailableSlots";
import { selectSuggestion } from "./suggestionUtils";

const ISO_DATE_TIME_PATTERN = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$/;

function resolveProviderCode(config, prefixText, tentativeBookingProviderCodes) {
  const match = prefixText.match(config.providerCodePattern);
  if (!match) return null;

  return config.providerSource === "text" ? match[1] : (tentativeBookingProviderCodes[match[1]] ?? null);
}

function DateTimePickerPanel({ providerCode, initialDate, onConfirm }) {
  const [view, setView] = useState("time");
  const [selectedDate, setSelectedDate] = useState(initialDate);
  const [calendarMonth, setCalendarMonth] = useState(initialDate.startOf("month"));
  const now = dayjs();

  const { data, isLoading } = useAvailableSlots(providerCode, selectedDate.format("YYYY-MM-DD"));
  // Backend slots are offset-bearing ISO8601 (business tz). dayjs has no tz plugin
  // loaded here, so dayjs(iso) would reinterpret the offset through the browser's
  // local timezone instead of preserving the business-local wall clock. Strip the
  // offset immediately (first 19 chars of ISO8601-with-offset are always the naive
  // YYYY-MM-DDTHH:mm:ss local portion) so every downstream dayjs() call in this
  // component treats the digits as opaque local time, not an absolute instant.
  const slots = (data?.slots ?? []).map((iso) => iso.slice(0, 19)).filter((naive) => dayjs(naive).isAfter(now));

  if (view === "calendar") {
    const startOfMonth = calendarMonth.startOf("month");
    const startWeekday = startOfMonth.day();
    const daysInMonth = calendarMonth.daysInMonth();
    const isPrevDisabled = calendarMonth.endOf("month").isBefore(now, "day");

    return (
      <div className="w-80 h-72 overflow-y-auto p-2 text-sm">
        <div className="mb-2 flex items-center justify-between">
          <span className="font-semibold">Pick a date</span>
          <button type="button" className="text-xs underline" onClick={() => setView("time")}>
            zoom in to today&apos;s times
          </button>
        </div>
        <div className="mb-2 flex items-center justify-between text-xs">
          <button
            type="button"
            disabled={isPrevDisabled}
            className="disabled:opacity-25"
            onClick={() => setCalendarMonth((m) => m.subtract(1, "month"))}
          >
            ‹ {calendarMonth.subtract(1, "month").format("MMM")}
          </button>
          <span className="font-medium">{calendarMonth.format("MMMM YYYY")}</span>
          <button type="button" onClick={() => setCalendarMonth((m) => m.add(1, "month"))}>
            {calendarMonth.add(1, "month").format("MMM")} ›
          </button>
        </div>
        <div className="grid grid-cols-7 gap-0.5 text-center">
          {["S", "M", "T", "W", "T", "F", "S"].map((d, i) => (
            <div key={i} className="text-[10px] opacity-50">{d}</div>
          ))}
          {Array.from({ length: startWeekday }).map((_, i) => (
            <div key={`pad-${i}`} />
          ))}
          {Array.from({ length: daysInMonth }).map((_, i) => {
            const day = startOfMonth.add(i, "day");
            const isPast = day.isBefore(now, "day");
            return (
              <button
                type="button"
                key={day.format("YYYY-MM-DD")}
                disabled={isPast}
                className={clsx(
                  "rounded py-1",
                  isPast && "cursor-not-allowed opacity-25 line-through",
                  day.isSame(selectedDate, "day") && "bg-blue-500 text-white",
                  day.isSame(now, "day") && !day.isSame(selectedDate, "day") && "border border-blue-400",
                )}
                onClick={() => {
                  setSelectedDate(day);
                  setView("time");
                }}
              >
                {day.date()}
              </button>
            );
          })}
        </div>
      </div>
    );
  }

  return (
    <div className="w-80 h-72 overflow-y-auto p-2 text-sm">
      <div className="mb-2 flex items-center justify-between">
        <span className="font-semibold">{selectedDate.isSame(now, "day") ? "Today" : selectedDate.format("MMM D")}</span>
        <button type="button" className="text-xs underline" onClick={() => setView("calendar")}>
          zoom out to pick a date ↓
        </button>
      </div>
      {!providerCode && <div className="opacity-60">Pick a provider first.</div>}
      {providerCode && isLoading && <div className="opacity-60">Loading…</div>}
      {providerCode && !isLoading && slots.length === 0 && (
        <div className="opacity-60">No open times this day.</div>
      )}
      {providerCode && !isLoading && slots.length > 0 && (
        <div className="grid grid-cols-3 gap-1">
          {slots.map((naive) => (
            <button
              key={naive}
              type="button"
              className="rounded border px-1 py-1 hover:bg-blue-100 dark:hover:bg-blue-950"
              onClick={() => onConfirm(naive)}
            >
              {dayjs(naive).format("h:mm A")}
            </button>
          ))}
        </div>
      )}
    </div>
  );
}

export function DateTimePickerPlugin() {
  const [editor] = useLexicalComposerContext();
  const { customers } = useCareApp();
  const [rawText, setRawText] = useState("");
  const [pendingDelete, setPendingDelete] = useState(false);
  const buttonRef = useRef(null);
  const wasGhostRef = useRef(false);

  useEffect(() => {
    return editor.registerUpdateListener(({ editorState }) => {
      editorState.read(() => setRawText($getRoot().getTextContent()));
    });
  }, [editor]);

  useEffect(() => {
    setPendingDelete(false);
  }, [rawText]);

  const lastNewlineIdx = rawText.lastIndexOf("\n");
  const lastLine = lastNewlineIdx === -1 ? rawText : rawText.slice(lastNewlineIdx + 1);
  const precedingText = lastNewlineIdx === -1 ? "" : rawText.slice(0, lastNewlineIdx + 1);

  const active = findActiveDateTimeSlot(lastLine);
  const isChip = Boolean(active && ISO_DATE_TIME_PATTERN.test(active.tail));

  const tentativeBookingProviderCodes = useMemo(() => {
    const pairs = filterCustomersByBookings(customers, "Tentative", (booking) => [booking.queue_id, booking.pro_code]);
    return Object.fromEntries(pairs.toJS());
  }, [customers]);

  useEffect(() => {
    if (!isChip) return undefined;

    return editor.registerCommand(
      KEY_BACKSPACE_COMMAND,
      (event) => {
        event?.preventDefault();
        if (!pendingDelete) {
          setPendingDelete(true);
          return true;
        }
        selectSuggestion(editor, precedingText + lastLine.slice(0, active.prefixLength));
        setPendingDelete(false);
        return true;
      },
      COMMAND_PRIORITY_HIGH,
    );
  }, [editor, isChip, pendingDelete, precedingText, lastLine, active]);

  // Auto-open the picker the moment the cursor reaches an empty date/time
  // slot, without fighting a deliberate user dismiss: this only fires on the
  // false->true transition into "ghost" (active, not yet a chip), tracked via
  // a ref rather than the Popover's own open state, so closing the picker
  // and typing a freeform date/time manually doesn't force it back open on
  // every render while the slot remains a ghost.
  const isGhost = Boolean(active) && !isChip;
  useEffect(() => {
    if (isGhost && !wasGhostRef.current) {
      buttonRef.current?.click();
    }
    wasGhostRef.current = isGhost;
  }, [isGhost]);

  if (!active) return null;

  const prefixText = lastLine.slice(0, active.prefixLength);
  const providerCode = resolveProviderCode(active.config, prefixText, tentativeBookingProviderCodes);
  const spacerText = precedingText + prefixText;
  const initialDate = isChip ? dayjs(active.tail) : dayjs();

  return (
    <Popover>
      <DateTimeChipOverlay
        active={active}
        isChip={isChip}
        pendingDelete={pendingDelete}
        spacerText={spacerText}
        buttonRef={buttonRef}
      />
      {/* Popover content is portaled, but React still bubbles its events through
          the *component* tree, not the DOM tree. Without stopping propagation
          here, every click inside this panel (zoom out, month nav, day select)
          would bubble up to Pill's onClick in index.jsx, which refocuses the
          Lexical editor — and Headless UI's Popover treats any focus landing
          outside its own button/panel as a reason to close itself. */}
      <PopoverPanel
        anchor="bottom start"
        className="pointer-events-auto z-50"
        onClick={(event) => event.stopPropagation()}
      >
        {({ close }) => (
          <DateTimePickerPanel
            providerCode={providerCode}
            initialDate={initialDate}
            onConfirm={(isoDateTime) => {
              selectSuggestion(editor, precedingText + prefixText + isoDateTime);
              close();
            }}
          />
        )}
      </PopoverPanel>
    </Popover>
  );
}
