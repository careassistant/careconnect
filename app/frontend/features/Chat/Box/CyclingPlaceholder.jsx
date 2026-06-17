import { useEffect, useRef, useState } from "react";

const MESSAGES = [
  "Type a message...",
  // NOTE: disable for now
  // "Press [Tab] Key to see options",
  // "[Up][Down] Key to cycle options",
];

const INTERVAL_MS = 30000;

export function CyclingPlaceholder({ placeholderRef, isTouch }) {
  const [index, setIndex] = useState(() =>
    Math.floor(Math.random() * MESSAGES.length),
  );
  const intervalRef = useRef(null);

  useEffect(() => {
    if (isTouch) return;
    intervalRef.current = setInterval(() => {
      setIndex((prev) => (prev + 1) % MESSAGES.length);
    }, INTERVAL_MS);
    return () => clearInterval(intervalRef.current);
  }, [isTouch]);

  return (
    <div
      ref={placeholderRef}
      className="pointer-events-none absolute top-[-1px] left-0 text-zinc-400 transition-opacity duration-300"
    >
      {isTouch ? "Type a message..." : MESSAGES[index]}
    </div>
  );
}
