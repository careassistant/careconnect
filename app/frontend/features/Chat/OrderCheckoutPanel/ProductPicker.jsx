import { useState, useEffect, useRef } from "react";
import { formatMoney } from "../moneyUtils";
import { Input } from "@/components/catalyst/input";

export function ProductPicker({ items, active, onAdd, onClose }) {
  const inputRef = useRef(null);
  const [query, setQuery] = useState("");

  useEffect(() => {
    if (active) {
      const t = setTimeout(() => inputRef.current?.focus(), 150);
      return () => clearTimeout(t);
    } else {
      setQuery("");
    }
  }, [active]);

  const filtered = items.filter((p) =>
    p.name.toLowerCase().includes(query.toLowerCase()),
  );

  return (
    <div
      className={`absolute inset-0 flex flex-col bg-white dark:bg-zinc-800 transition-transform duration-300 ease-in-out ${active ? "translate-y-0" : "translate-y-full"}`}
    >
      <div className="px-4 py-2.5 border-b border-zinc-100 dark:border-zinc-700/60 flex items-center gap-2 flex-shrink-0">
        <Input
          ref={inputRef}
          type="text"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          placeholder="Search products & services..."
          className="flex-1"
        />
        <button
          type="button"
          onClick={onClose}
          className="text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 transition text-base leading-none flex-shrink-0"
          aria-label="Close picker"
        >
          ×
        </button>
      </div>
      <div className="flex-1 overflow-y-auto">
        {filtered.length === 0 ? (
          <p className="px-4 py-4 text-xs text-zinc-400 italic text-center">
            No results
          </p>
        ) : (
          filtered.map((item) => (
            <button
              key={item.id}
              type="button"
              onClick={() => onAdd(item)}
              className="w-full flex items-center justify-between gap-2 px-4 py-2.5 text-left hover:bg-zinc-50 dark:hover:bg-zinc-700/40 transition border-b border-zinc-50 dark:border-zinc-700/30 last:border-0"
            >
              <span className="text-sm text-zinc-700 dark:text-zinc-300 truncate">
                {item.name}
              </span>
              <span className="text-sm font-medium tabular-nums text-teal-600 dark:text-teal-400 flex-shrink-0">
                {formatMoney(item.price)}
              </span>
            </button>
          ))
        )}
      </div>
    </div>
  );
}
