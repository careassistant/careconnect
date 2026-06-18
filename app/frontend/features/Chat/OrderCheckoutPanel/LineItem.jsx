import { useState, useRef } from "react";
import clsx from "clsx";
import { formatMoney } from "../moneyUtils";
import { useClickOutside } from "@/hooks/useClickOutside";

function Amount({ item }) {
  const isCredit = item.direction === "credit";

  return (
    <span
      className={clsx(
        "ml-auto text-xs flex-shrink-0 font-medium tabular-nums",
        isCredit ? "text-green-600 dark:text-green-400" : "text-zinc-600 dark:text-zinc-300",
      )}
    >
      {isCredit ? "−" : ""}
      {formatMoney(item.amount)}
    </span>
  );
}

export function LineItem({ item, isAdjustment = false, onRemove }) {
  const [selected, setSelected] = useState(false);
  const rowRef = useRef(null);
  const isCredit = item.direction === "credit";

  useClickOutside(rowRef, () => setSelected(false), { enabled: selected });

  return (
    <div
      ref={rowRef}
      role="button"
      tabIndex={0}
      onClick={() => setSelected((s) => !s)}
      onKeyDown={(e) => e.key === "Enter" && setSelected((s) => !s)}
      className={clsx(
        "flex items-center gap-2 min-h-[44px] px-1 -mx-1 rounded cursor-pointer transition-colors select-none",
        selected ? "bg-zinc-100 dark:bg-zinc-700/60" : "hover:bg-zinc-50 dark:hover:bg-zinc-700/30",
      )}
    >
      <span
        className={clsx(
          "text-xs truncate",
          isCredit ? "text-green-600 dark:text-green-400" : "text-zinc-500 dark:text-zinc-400",
        )}
      >
        <span className={clsx(isAdjustment && "pl-10")}>
          {selected && (
            <button
              type="button"
              onClick={(e) => {
                e.stopPropagation();
                onRemove?.();
              }}
              className="cursor-pointer inline-flex items-center justify-center size-7 -ml-1 mr-0.5 rounded-full text-zinc-400 hover:text-red-500 active:bg-red-50 dark:active:bg-red-900/30 dark:hover:text-red-400 transition-colors"
              aria-label={`Remove ${item.description}`}
            >
              <svg viewBox="0 0 16 16" fill="currentColor" className="size-3.5">
                <path d="M6.5 1h3a.5.5 0 0 1 0 1h-3a.5.5 0 0 1 0-1Z" />
                <path
                  fillRule="evenodd"
                  d="M2 4.5a.5.5 0 0 1 .5-.5h11a.5.5 0 0 1 0 1H13v8a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V5H2.5a.5.5 0 0 1-.5-.5ZM5 5v8h6V5H5Z"
                />
              </svg>
            </button>
          )}
          {item.description}
        </span>
        {item.unit_qty > 1 && (
          <span className="ml-1 text-zinc-400">× {item.unit_qty}</span>
        )}
        {item.percentage_display && (
          <span className="ml-1 text-zinc-400">
            ({item.percentage_display})
          </span>
        )}
      </span>
      <Amount item={item} />
    </div>
  );
}
