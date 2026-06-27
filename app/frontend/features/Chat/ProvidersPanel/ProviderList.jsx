import { useNavigate } from "react-router-dom";
import { formatTime } from "../Box/timeUtils";

function SectionHeader({ label, count }) {
  return (
    <div
      className="px-4 py-1.5 flex items-center gap-2 border-b"
      style={{ borderColor: "var(--cc-panel-divider)" }}
    >
      <span
        className="text-[10px] font-semibold uppercase tracking-wider"
        style={{ color: "var(--cc-panel-header-text)" }}
      >
        {label}
      </span>
      <span
        className="text-[10px] font-bold"
        style={{ color: "var(--cc-panel-header-text)" }}
      >
        {count}
      </span>
    </div>
  );
}

function ProviderRow({ provider }) {
  const navigate = useNavigate();
  const isInSession = provider.availability === "busy";
  const queue = provider.in_progress_queue;

  return (
    <div
      onClick={() => navigate(`/providers/${provider.id}`)}
      className="px-4 py-2.5 flex items-start gap-3 border-b last:border-0 cursor-pointer hover:bg-zinc-950/5 dark:hover:bg-white/5"
      style={{ borderColor: "var(--cc-panel-divider)" }}
    >
      <span
        className={`flex-shrink-0 mt-[7px] size-2 rounded-full ${isInSession ? "bg-teal-500" : "bg-green-400"}`}
      />

      <div className="flex-1 min-w-0">
        <div className="flex items-center gap-2">
          <span className="text-sm font-medium text-zinc-800 dark:text-zinc-100 truncate">
            {provider.name}
          </span>
          <span className="flex-shrink-0 text-xs text-zinc-400 dark:text-zinc-500">
            #{provider.code ?? provider.id}
          </span>
        </div>

        {isInSession && queue ? (
          <>
            <span className="block text-xs text-zinc-500 dark:text-zinc-400 truncate mt-0.5">
              {queue.customer_full_name}
              <span className="text-zinc-300 dark:text-zinc-600 mx-1">·</span>
              {queue.service}
            </span>
            <span className="block text-[11px] text-teal-500 dark:text-teal-400 mt-0.5">
              {queue.in_session_since
                ? `Since ${formatTime(queue.in_session_since)}`
                : "In session"}
            </span>
          </>
        ) : (
          <span className="block text-[11px] text-green-500 dark:text-green-400 mt-0.5">
            Available
          </span>
        )}
      </div>

      {isInSession && queue && (
        <span className="flex-shrink-0 text-xs text-zinc-300 dark:text-zinc-600 mt-0.5">
          #{queue.position}
        </span>
      )}
    </div>
  );
}

export function ProviderList({ providers }) {
  const inSession = providers.filter((p) => p.availability === "busy");
  const available = providers.filter((p) => p.availability === "available");

  if (providers.size === 0) {
    return (
      <div
        className="flex items-center justify-center h-full py-12 text-sm"
        style={{ color: "var(--cc-panel-empty-text)" }}
      >
        No providers on duty
      </div>
    );
  }

  return (
    <div>
      {inSession.size > 0 && (
        <>
          <SectionHeader label="In session" count={inSession.size} />
          {inSession.toArray().map((p, i) => (
            <ProviderRow key={p.code ?? p.id ?? i} provider={p} />
          ))}
        </>
      )}
      {available.size > 0 && (
        <>
          <SectionHeader label="Available" count={available.size} />
          {available.toArray().map((p, i) => (
            <ProviderRow key={p.code ?? p.id ?? i} provider={p} />
          ))}
        </>
      )}
    </div>
  );
}
