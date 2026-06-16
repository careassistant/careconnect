import { useCallback, useEffect, useState } from "react";
import { useWebauthn } from "@/features/Auth/useWebauthn";

function csrfToken() {
  return document.querySelector('meta[name="csrf-token"]')?.content;
}

export function AccountSettingsPage() {
  const { isSupported, loading: enrollLoading, error: enrollError, register } = useWebauthn();
  const [credentials, setCredentials] = useState([]);
  const [fetchError, setFetchError] = useState(null);
  const [removing, setRemoving] = useState(null);

  const fetchCredentials = useCallback(async () => {
    try {
      const res = await fetch("/accounts/webauthn/registrations", {
        headers: { Accept: "application/json" },
      });
      if (res.ok) {
        setCredentials(await res.json());
      }
    } catch {
      setFetchError("Failed to load credentials.");
    }
  }, []);

  useEffect(() => {
    fetchCredentials();
  }, [fetchCredentials]);

  async function handleAdd() {
    const ua = navigator.userAgent;
    const deviceName = ua.includes("iPhone") ? "iPhone"
      : ua.includes("iPad") ? "iPad"
      : ua.includes("Mac") ? "Mac"
      : ua.includes("Android") ? "Android"
      : null;

    const ok = await register(deviceName);
    if (ok) fetchCredentials();
  }

  async function handleRemove(credentialId) {
    setRemoving(credentialId);
    try {
      const res = await fetch(`/accounts/webauthn/registrations/${encodeURIComponent(credentialId)}`, {
        method: "DELETE",
        headers: { "X-CSRF-Token": csrfToken(), Accept: "application/json" },
      });
      if (res.ok) {
        setCredentials((prev) => prev.filter((c) => c.id !== credentialId));
      } else {
        setFetchError("Failed to remove credential. Please try again.");
      }
    } finally {
      setRemoving(null);
    }
  }

  return (
    <div className="mx-auto max-w-2xl px-4 py-8">
      <h1 className="text-xl font-semibold text-zinc-900 dark:text-white">Account settings</h1>

      <section className="mt-8">
        <div className="flex items-center justify-between">
          <div>
            <h2 className="text-base font-semibold text-zinc-900 dark:text-white">
              Biometric login
            </h2>
            <p className="mt-1 text-sm text-zinc-500 dark:text-zinc-400">
              Devices enrolled for biometric sign-in.
            </p>
          </div>
          {isSupported && (
            <button
              type="button"
              onClick={handleAdd}
              disabled={enrollLoading}
              className="rounded-lg border border-zinc-200 px-3 py-1.5 text-sm font-medium text-zinc-700 hover:bg-zinc-50 disabled:opacity-50 dark:border-zinc-700 dark:text-zinc-300 dark:hover:bg-zinc-800"
            >
              {enrollLoading ? "Setting up…" : "Add device"}
            </button>
          )}
        </div>

        {enrollError && (
          <p className="mt-2 text-sm text-red-600 dark:text-red-400">{enrollError}</p>
        )}
        {fetchError && (
          <p className="mt-2 text-sm text-red-600 dark:text-red-400">{fetchError}</p>
        )}

        {credentials.length === 0 ? (
          <p className="mt-4 text-sm text-zinc-400 dark:text-zinc-500">
            No biometric devices enrolled.
          </p>
        ) : (
          <ul className="mt-4 divide-y divide-zinc-100 rounded-xl border border-zinc-200 dark:divide-zinc-800 dark:border-zinc-700">
            {credentials.map((cred) => (
              <li key={cred.id} className="flex items-center justify-between px-4 py-3">
                <div>
                  <p className="text-sm font-medium text-zinc-800 dark:text-zinc-200">
                    {cred.device_name || "Unknown device"}
                  </p>
                  <p className="text-xs text-zinc-400 dark:text-zinc-500">
                    Added {new Date(cred.created_at).toLocaleDateString()}
                  </p>
                </div>
                <button
                  type="button"
                  onClick={() => handleRemove(cred.id)}
                  disabled={removing === cred.id}
                  className="text-sm text-red-500 hover:text-red-700 disabled:opacity-50 dark:text-red-400 dark:hover:text-red-300"
                >
                  {removing === cred.id ? "Removing…" : "Remove"}
                </button>
              </li>
            ))}
          </ul>
        )}
      </section>
    </div>
  );
}
