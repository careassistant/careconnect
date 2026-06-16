import { useEffect, useState } from "react";
import { Button } from "@/components/catalyst/button";
import {
  Dialog,
  DialogActions,
  DialogBody,
  DialogDescription,
  DialogTitle,
} from "@/components/catalyst/dialog";
import { useWebauthn } from "./useWebauthn";

function guessDeviceName() {
  const ua = navigator.userAgent;
  if (ua.includes("iPhone")) return "iPhone";
  if (ua.includes("iPad")) return "iPad";
  if (ua.includes("Mac")) return "Mac";
  if (ua.includes("Android")) return "Android";
  return null;
}

export function BiometricEnrollmentModal() {
  const { isSupported, loading, error, register } = useWebauthn();
  const [open, setOpen] = useState(false);
  const [accountId] = useState(() => document.body.dataset.accountId);

  useEffect(() => {
    const shouldPrompt = document.body.dataset.biometricPrompt === "true";
    const dismissed = localStorage.getItem(`biometric_dismissed_${accountId}`);
    if (shouldPrompt && isSupported && !dismissed) {
      setOpen(true);
    }
  }, [accountId, isSupported]);

  function dismiss() {
    localStorage.setItem(`biometric_dismissed_${accountId}`, "1");
    setOpen(false);
  }

  async function handleEnable() {
    const ok = await register(guessDeviceName());
    if (ok) setOpen(false);
  }

  if (!open) return null;

  return (
    <Dialog open onClose={dismiss} size="sm">
      <DialogTitle>Enable biometric login?</DialogTitle>
      <DialogDescription>
        Sign in faster next time using Face ID, Touch ID, or your device PIN.
      </DialogDescription>
      {error && (
        <DialogBody>
          <p className="text-sm text-red-600 dark:text-red-400">{error}</p>
        </DialogBody>
      )}
      <DialogActions>
        <Button plain onClick={dismiss}>
          Not now
        </Button>
        <Button onClick={handleEnable} disabled={loading}>
          {loading ? "Setting up…" : "Enable"}
        </Button>
      </DialogActions>
    </Dialog>
  );
}
