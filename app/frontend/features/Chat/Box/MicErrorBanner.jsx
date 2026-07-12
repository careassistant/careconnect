import { useEffect } from "react";

const AUTO_DISMISS_MS = 4000;

export function MicErrorBanner({ message, onDismiss = () => {} }) {
  useEffect(() => {
    if (!message) return;
    const id = setTimeout(onDismiss, AUTO_DISMISS_MS);
    return () => clearTimeout(id);
  }, [message, onDismiss]);

  if (!message) return null;

  return (
    <div className="mx-4 mb-1 flex items-center gap-2 rounded-lg bg-red-50 px-3 py-2 text-sm text-red-600 dark:bg-red-950 dark:text-red-400">
      <span aria-hidden="true">⚠</span>
      {message}
    </div>
  );
}
