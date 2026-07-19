import { useEffect, useRef, useState } from "react";
import clsx from "clsx";

const SAMPLE_INTERVAL_MS = 100;
const MAX_SAMPLES = 48;
const MIN_BAR_PX = 2;
const MAX_BAR_PX = 16;

// Scrolling amplitude history: newest sample at the right edge, history
// drifting left — same span-with-inline-height technique as the old 4-bar
// mini waveform, just with a ring buffer of recent samples.
export function WaveformStrip({ amplitude, paused = false }) {
  const [samples, setSamples] = useState([]);
  // The interval callback reads the latest amplitude through a ref so the
  // interval itself isn't torn down and recreated on every amplitude tick.
  const amplitudeRef = useRef(amplitude);
  amplitudeRef.current = amplitude;

  useEffect(() => {
    if (paused) return;
    const id = setInterval(() => {
      setSamples((prev) => [
        ...prev.slice(-(MAX_SAMPLES - 1)),
        amplitudeRef.current,
      ]);
    }, SAMPLE_INTERVAL_MS);
    return () => clearInterval(id);
  }, [paused]);

  return (
    <div
      data-testid="waveform-strip"
      className={clsx(
        "flex h-4 flex-1 items-center justify-end gap-0.5 overflow-hidden",
        paused && "opacity-50",
      )}
    >
      {samples.map((amp, i) => (
        <span
          key={i}
          className="w-0.5 shrink-0 rounded-full bg-[var(--cc-input-icon-muted)]"
          style={{
            height: `${MIN_BAR_PX + amp * (MAX_BAR_PX - MIN_BAR_PX)}px`,
          }}
        />
      ))}
    </div>
  );
}
