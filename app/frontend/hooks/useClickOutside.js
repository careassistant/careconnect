import { useEffect, useRef } from "react";

export function useClickOutside(ref, handler, { enabled = true } = {}) {
  const handlerRef = useRef(handler);
  handlerRef.current = handler;

  useEffect(() => {
    if (!enabled) return;

    function onMouseDown(e) {
      if (ref.current && !ref.current.contains(e.target)) {
        handlerRef.current(e);
      }
    }

    document.addEventListener("mousedown", onMouseDown, { capture: true });
    return () =>
      document.removeEventListener("mousedown", onMouseDown, { capture: true });
  }, [ref, enabled]);
}
