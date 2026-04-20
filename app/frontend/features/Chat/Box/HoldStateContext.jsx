import { createContext, useContext, useMemo, useState } from "react";

/**
 * HoldStateContext — shared between ClearButton, SendButton, and HoldProgressBar
 * inside a single ChatBox. Only one hold can be active at a time.
 *
 * value:
 *   active: 'idle' | 'submit' | 'clear'
 *   progress: 0..1
 *   setHoldState({ active, progress }): setter passed to buttons
 */
export const HoldStateContext = createContext({
  active: "idle",
  progress: 0,
  setHoldState: () => {},
});

export function HoldStateProvider({ children }) {
  const [state, setState] = useState({ active: "idle", progress: 0 });
  const value = useMemo(() => ({ ...state, setHoldState: setState }), [state]);
  return (
    <HoldStateContext.Provider value={value}>
      {children}
    </HoldStateContext.Provider>
  );
}

export function useHoldState() {
  return useContext(HoldStateContext);
}
