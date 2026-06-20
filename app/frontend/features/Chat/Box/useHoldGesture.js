import { useCallback, useEffect, useRef, useState } from "react";

/**
 * useHoldGesture — pointer-only hold-to-confirm primitive.
 *
 * Starts a RAF loop on pointer-down that advances `progress` from 0 → 1
 * over `duration` ms. Calls `onComplete` once when progress reaches 1.
 * Cancels and resets on pointer up / leave / cancel before completion.
 */
export function useHoldGesture({
  duration = 1000,
  startDelay = 150,
  onComplete,
  disabled = false,
} = {}) {
  const [progress, setProgress] = useState(0);
  const [action, setAction] = useState("idle");
  const startRef = useRef(null);
  const rafRef = useRef(null);
  const pendingRef = useRef(null);
  const onCompleteRef = useRef(onComplete);
  onCompleteRef.current = onComplete;

  const cancel = useCallback(() => {
    if (pendingRef.current != null) {
      clearTimeout(pendingRef.current);
      pendingRef.current = null;
    }
    if (rafRef.current != null) {
      if (typeof cancelAnimationFrame === "function")
        cancelAnimationFrame(rafRef.current);
      rafRef.current = null;
    }
    startRef.current = null;
    setProgress(0);
    setAction("idle");
  }, []);

  const tick = useCallback(() => {
    if (startRef.current == null) return;
    const elapsed = Date.now() - startRef.current;
    const p = Math.min(elapsed / duration, 1);
    setProgress(p);
    if (p >= 1) {
      const fire = onCompleteRef.current;
      cancel();
      if (fire) fire();
      return;
    }
    rafRef.current = requestAnimationFrame(tick);
  }, [duration, cancel]);

  const isPressed = useCallback(
    () => pendingRef.current != null || startRef.current != null,
    [],
  );

  const onPointerDown = useCallback(
    (e) => {
      if (disabled) return;
      e?.preventDefault?.();
      pendingRef.current = setTimeout(() => {
        pendingRef.current = null;
        startRef.current = Date.now();
        setAction("holding");
        rafRef.current = requestAnimationFrame(tick);
      }, startDelay);
    },
    [disabled, startDelay, tick],
  );

  const onPointerUp = useCallback(
    (e) => {
      e?.preventDefault?.();
      if (isPressed()) cancel();
    },
    [isPressed, cancel],
  );

  const onPointerLeave = useCallback(() => {
    if (isPressed()) cancel();
  }, [isPressed, cancel]);
  const onPointerCancel = useCallback(() => {
    if (isPressed()) cancel();
  }, [isPressed, cancel]);

  useEffect(() => cancel, [cancel]);

  return {
    progress,
    action,
    isActive: action === "holding",
    cancel,
    handlers: { onPointerDown, onPointerUp, onPointerLeave, onPointerCancel },
  };
}
