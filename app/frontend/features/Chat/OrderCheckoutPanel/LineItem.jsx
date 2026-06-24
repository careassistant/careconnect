import { useState, useRef } from "react";
import { useDrag } from "@use-gesture/react";
import clsx from "clsx";
import { formatMoney } from "../moneyUtils";
import { useClickOutside } from "@/hooks/useClickOutside";

const OPEN_THRESHOLD_PX = 80;
const COMMIT_THRESHOLD_PX = 200;
const DELETE_THRESHOLD_PX = 250;
const SWIPE_VELOCITY = 0.3;
const STEPPER_OPEN_PX = 152;
const SETTLE_MS = 220;

function Amount({ item }) {
  const isCredit = item.direction === "credit";

  return (
    <span
      className={clsx(
        "ml-auto text-xs flex-shrink-0 font-medium tabular-nums",
        isCredit
          ? "text-green-600 dark:text-green-400"
          : "text-zinc-600 dark:text-zinc-300",
      )}
    >
      {isCredit ? "−" : ""}
      {formatMoney(item.amount)}
    </span>
  );
}

function StepperButton({ label, disabled, onClick, children }) {
  return (
    <button
      type="button"
      aria-label={label}
      disabled={disabled}
      onClick={(e) => {
        e.stopPropagation();
        onClick();
      }}
      className={clsx(
        "inline-flex size-9 items-center justify-center rounded-full text-lg font-bold leading-none",
        "bg-white/80 text-zinc-700 shadow-sm dark:bg-zinc-900/70 dark:text-zinc-100",
        disabled && "opacity-40",
      )}
    >
      {children}
    </button>
  );
}

export function LineItem({
  item,
  isAdjustment = false,
  onRemove,
  onUpdateQty,
}) {
  const canEditQty = !!onUpdateQty;
  const isCredit = item.direction === "credit";

  const rowRef = useRef(null);
  const [dragX, setDragX] = useState(0);
  const [settling, setSettling] = useState(false);
  const [open, setOpen] = useState(false);
  const [qty, setQty] = useState(item.unit_qty);

  const changed = qty !== item.unit_qty;

  const close = () => {
    setOpen(false);
    setQty(item.unit_qty);
    setDragX(0);
  };

  useClickOutside(rowRef, close, { enabled: open });

  const bind = useDrag(
    ({ active, movement: [mx], velocity: [vx], cancel }) => {
      // Swipe right → remove (all items).
      if (mx > 0) {
        if (open) {
          cancel();
          return;
        }
        if (active) {
          setDragX(mx);
          return;
        }
        // vx is unsigned (magnitude only); the mx > 0 outer guard ensures this only fires on rightward flicks.
        const shouldRemove = mx >= DELETE_THRESHOLD_PX || vx > SWIPE_VELOCITY;
        setSettling(true);
        if (shouldRemove) {
          setDragX(window.innerWidth);
          setTimeout(() => {
            onRemove?.();
            setDragX(0);
            setSettling(false);
          }, SETTLE_MS);
        } else {
          setDragX(0);
          setTimeout(() => setSettling(false), 180);
        }
        return;
      }

      // Swipe left → qty stepper (core items only).
      if (!canEditQty) {
        cancel();
        return;
      }
      if (active) {
        setDragX(mx);
        return;
      }

      const pastCommit = mx <= -COMMIT_THRESHOLD_PX || vx > SWIPE_VELOCITY;
      if (open && changed && pastCommit) {
        setSettling(true);
        setDragX(-window.innerWidth);
        const committedQty = qty;
        setTimeout(() => {
          onUpdateQty?.(committedQty);
          close();
          setSettling(false);
        }, SETTLE_MS);
        return;
      }

      setSettling(true);
      if (mx <= -OPEN_THRESHOLD_PX || open) {
        setOpen(true);
        setDragX(-STEPPER_OPEN_PX);
      } else {
        setDragX(0);
      }
      setTimeout(() => setSettling(false), 180);
    },
    {
      axis: "x",
      filterTaps: true,
      enabled: !settling,
      from: () => [dragX, 0],
    },
  );

  const swipeRight = dragX > 0;
  const showStepper = canEditQty && (dragX < 0 || open);
  const atDeleteThreshold = dragX >= DELETE_THRESHOLD_PX;
  const atCommitThreshold = changed && dragX <= -COMMIT_THRESHOLD_PX;

  return (
    <div ref={rowRef} className="relative overflow-hidden">
      {swipeRight && (
        <div
          className={clsx(
            "absolute inset-0 flex items-center px-5",
            atDeleteThreshold ? "bg-red-500" : "bg-red-400",
          )}
        >
          <svg
            viewBox="0 0 16 16"
            fill="currentColor"
            className="size-4 text-white"
          >
            <path d="M6.5 1h3a.5.5 0 0 1 0 1h-3a.5.5 0 0 1 0-1Z" />
            <path
              fillRule="evenodd"
              d="M2 4.5a.5.5 0 0 1 .5-.5h11a.5.5 0 0 1 0 1H13v8a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V5H2.5a.5.5 0 0 1-.5-.5ZM5 5v8h6V5H5Z"
            />
          </svg>
        </div>
      )}

      {showStepper && (
        <div
          className={clsx(
            "absolute inset-0 flex items-center justify-end gap-3 px-4",
            atCommitThreshold
              ? "bg-teal-500"
              : "bg-teal-50 dark:bg-teal-900/20",
          )}
        >
          {atCommitThreshold && (
            <span className="mr-auto text-xs font-bold text-white">
              Save × {qty}
            </span>
          )}
          <StepperButton
            label="Decrease quantity"
            disabled={qty <= 1}
            onClick={() => setQty((q) => Math.max(1, q - 1))}
          >
            −
          </StepperButton>
          <span className="min-w-5 text-center text-sm font-semibold tabular-nums text-zinc-800 dark:text-zinc-100">
            {qty}
          </span>
          <StepperButton
            label="Increase quantity"
            onClick={() => setQty((q) => q + 1)}
          >
            +
          </StepperButton>
        </div>
      )}

      <div
        {...bind()}
        role="button"
        tabIndex={0}
        className="relative flex min-h-[52px] cursor-grab items-center gap-2 px-1 -mx-1 select-none"
        style={{
          transform: `translateX(${dragX}px)`,
          transition: settling ? `transform ${SETTLE_MS}ms ease` : "none",
          backgroundColor: "var(--cc-panel-bg)",
          touchAction: "pan-y",
          willChange: "transform",
        }}
      >
        <span
          className={clsx(
            "text-xs truncate",
            isCredit
              ? "text-green-600 dark:text-green-400"
              : "text-zinc-500 dark:text-zinc-400",
          )}
        >
          <span className={clsx(isAdjustment && "pl-10")}>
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
    </div>
  );
}
