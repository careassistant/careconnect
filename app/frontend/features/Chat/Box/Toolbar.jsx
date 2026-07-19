import { CheckIcon, XMarkIcon } from "@heroicons/react/20/solid";
import { MicButton } from "./MicButton";
import { SendButton } from "./SendButton";
import { WaveformStrip } from "./WaveformStrip";
import { useCareApp } from "@/features/Chat/CareAppContext";

// Bottom row of the composer pill. Normal mode: Mic + Send right-aligned.
// Dictation mode: waveform strip with discard (✕) / accept (✓) — Mic and
// Send unmount entirely, which is why dictation state lives in useDictation
// at Pill level rather than inside MicButton.
export function Toolbar({
  dictation,
  isTouch,
  committedLines,
  onSubmit,
  onSubmitted,
}) {
  const { cableConnected } = useCareApp();

  if (dictation.dictating) {
    return (
      <div className="flex items-center gap-2">
        <WaveformStrip
          amplitude={dictation.amplitude}
          paused={dictation.finalizing}
        />
        <button
          type="button"
          aria-label="Discard dictation"
          title="Discard"
          disabled={dictation.finalizing}
          onClick={dictation.discard}
          className="flex size-11 shrink-0 items-center justify-center rounded-full text-[var(--cc-input-icon-muted)] transition hover:text-[var(--cc-danger)] disabled:opacity-50"
        >
          <XMarkIcon className="size-5" />
        </button>
        <button
          type="button"
          aria-label="Accept dictation"
          title="Accept"
          disabled={dictation.finalizing}
          onClick={dictation.stop}
          className="flex size-11 shrink-0 items-center justify-center rounded-full transition disabled:opacity-50"
          style={{
            background: dictation.finalizing
              ? "var(--cc-accent-disabled)"
              : "var(--cc-accent)",
            color: "var(--cc-accent-text)",
          }}
        >
          <CheckIcon className="size-5" />
        </button>
      </div>
    );
  }

  return (
    <div className="flex items-center justify-end gap-2">
      <MicButton
        supported={dictation.supported}
        disabled={!cableConnected}
        onPress={dictation.start}
      />
      <SendButton
        onSubmit={onSubmit}
        isTouch={isTouch}
        committedLines={committedLines}
        onSubmitted={onSubmitted}
      />
    </div>
  );
}
