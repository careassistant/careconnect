import { useState } from "react";
import { Button } from "@/components/catalyst/button";
import { type WorkingHour, useDeleteWorkingHour } from "./useWorkingHours";

const WDAY_LABELS = [
  "Sunday",
  "Monday",
  "Tuesday",
  "Wednesday",
  "Thursday",
  "Friday",
  "Saturday",
];

function formatHour(hour: number): string {
  return String(hour).padStart(2, "0") + ":00";
}

type Props = {
  providerId: number | string;
  workingHours: WorkingHour[];
  showSlots?: boolean;
  onEdit: (wh: WorkingHour) => void;
};

export function WorkingHourList({
  providerId,
  workingHours,
  showSlots = false,
  onEdit,
}: Props) {
  const deleteMutation = useDeleteWorkingHour(providerId);
  const [deletingId, setDeletingId] = useState<number | null>(null);

  function handleDelete(wh: WorkingHour) {
    if (!confirm("Remove this time slot?")) return;
    setDeletingId(wh.id);
    deleteMutation.mutate(wh.id, { onSettled: () => setDeletingId(null) });
  }

  const grouped = WDAY_LABELS.reduce<Record<string, WorkingHour[]>>(
    (acc, label, idx) => {
      acc[label] = workingHours.filter((wh) => wh.wday === idx);
      return acc;
    },
    {}
  );

  return (
    <div className="space-y-4">
      {WDAY_LABELS.map((day) => (
        <div key={day}>
          <h3 className="text-sm font-semibold text-zinc-700 dark:text-zinc-300 mb-1">
            {day}
          </h3>
          {grouped[day].length === 0 ? (
            <p className="text-xs text-zinc-400 pl-2">(no slots)</p>
          ) : (
            <div className="space-y-1">
              {grouped[day].map((wh) => (
                <div
                  key={wh.id}
                  className="flex items-center gap-4 pl-2 text-sm text-zinc-600 dark:text-zinc-300"
                >
                  <span className="font-mono">
                    {formatHour(wh.opening)} – {formatHour(wh.closing)}
                  </span>
                  {showSlots && (
                    <span className="text-zinc-400 text-xs">
                      slots: {wh.slots}
                    </span>
                  )}
                  <div className="ml-auto flex gap-2">
                    <Button outline onClick={() => onEdit(wh)}>
                      Edit
                    </Button>
                    <Button
                      outline
                      onClick={() => handleDelete(wh)}
                      disabled={deletingId === wh.id}
                    >
                      Delete
                    </Button>
                  </div>
                </div>
              ))}
            </div>
          )}
        </div>
      ))}
    </div>
  );
}
