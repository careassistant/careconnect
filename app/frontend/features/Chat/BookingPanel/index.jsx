import { useState } from "react";
import { ChevronLeftIcon, ChevronRightIcon } from "@heroicons/react/24/outline";
import { PanelShell } from "../PanelShell";
import { useCareApp } from "../CareAppContext";
import { BookingAgenda } from "./BookingAgenda";
import { formatRangeLabel, shiftDate } from "./dateRange";

const VIEW_MODES = ["day", "week", "month"];

export function BookingPanel() {
  const { bookings } = useCareApp();
  const [viewMode, setViewMode] = useState("week");
  const [currentDate, setCurrentDate] = useState(() => new Date());

  return (
    <PanelShell title="Bookings">
      <div
        className="flex items-center justify-between border-b px-4 py-2"
        style={{ borderColor: "var(--cc-panel-divider)" }}
      >
        <button
          type="button"
          aria-label="Previous"
          onClick={() => setCurrentDate((d) => shiftDate(d, viewMode, -1))}
        >
          <ChevronLeftIcon className="size-4" />
        </button>
        <span aria-label="Current range" className="text-sm font-medium">
          {formatRangeLabel(viewMode, currentDate)}
        </span>
        <button
          type="button"
          aria-label="Next"
          onClick={() => setCurrentDate((d) => shiftDate(d, viewMode, 1))}
        >
          <ChevronRightIcon className="size-4" />
        </button>
      </div>

      <div
        className="flex gap-1 border-b px-4 py-2"
        style={{ borderColor: "var(--cc-panel-divider)" }}
        role="tablist"
      >
        {VIEW_MODES.map((mode) => (
          <button
            key={mode}
            type="button"
            role="tab"
            aria-selected={viewMode === mode}
            onClick={() => setViewMode(mode)}
            className="rounded px-2 py-1 text-xs capitalize"
            style={{
              background:
                viewMode === mode ? "var(--cc-accent)" : "transparent",
              color:
                viewMode === mode
                  ? "var(--cc-accent-text)"
                  : "var(--cc-panel-header-text)",
            }}
          >
            {mode}
          </button>
        ))}
      </div>

      <BookingAgenda
        bookings={bookings}
        viewMode={viewMode}
        currentDate={currentDate}
      />
    </PanelShell>
  );
}
