import { MicrophoneIcon } from "@heroicons/react/20/solid";

// Dumb trigger — dictation state lives in useDictation at Pill level so it
// survives this button unmounting when the toolbar swaps to dictation mode.
export function MicButton({ supported, disabled = false, onPress }) {
  if (!supported || document.body.dataset.chatMic !== "true") return null;

  return (
    <button
      type="button"
      aria-label="Start dictation"
      title="Tap to speak"
      disabled={disabled}
      onClick={onPress}
      className="flex size-11 shrink-0 items-center justify-center rounded-full text-[var(--cc-input-icon-muted)] transition"
    >
      <MicrophoneIcon className="size-5" />
    </button>
  );
}
