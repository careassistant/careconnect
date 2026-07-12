import { useCallback, useEffect, useRef } from "react";
import { $getRoot } from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { selectSuggestion } from "./suggestionUtils";
import { useSpeechToText } from "./useSpeechToText";
import { useCareApp } from "@/features/Chat/CareAppContext";

// Relative height multipliers for the 4 waveform bars — gives visual
// variety from a single amplitude signal instead of 4 bars moving in lockstep.
const BAR_COEFFICIENTS = [0.5, 1, 0.75, 1.15];

export function MicButton({
  onListeningChange = () => {},
  onError = () => {},
  onCancelReady = () => {},
}) {
  const [editor] = useLexicalComposerContext();
  const { cableConnected } = useCareApp();
  const baseTextRef = useRef("");

  const handleTranscriptChange = useCallback(
    (transcript) => {
      const base = baseTextRef.current;
      const combined = base && transcript ? `${base} ${transcript}` : base || transcript;
      selectSuggestion(editor, combined);
    },
    [editor],
  );

  const { supported, isListening, isFinalizing, amplitude, start, stop, cancel } =
    useSpeechToText({ onTranscriptChange: handleTranscriptChange, onError });

  useEffect(() => {
    onListeningChange(isListening || isFinalizing);
  }, [isListening, isFinalizing, onListeningChange]);

  useEffect(() => {
    onCancelReady(cancel);
  }, [cancel, onCancelReady]);

  // Release the mic if the cable drops mid-session — the button becomes
  // disabled below so tapping it to stop is no longer possible. A graceful
  // stop() still runs one final transcription pass so any dictated words
  // remain in the input for review once the connection returns; Send stays
  // gated on cableConnected separately, so this never risks an unintended
  // submit.
  //
  // Debounced rather than immediate: ActionCable's ConnectionMonitor can
  // force a reconnect (a real, brief cableConnected: false -> true blip)
  // if the main thread is busy running Whisper inference for longer than
  // its stale-ping threshold. Stopping on that leading edge would kill
  // dictation on a connection that was about to recover on its own, which
  // in practice fires right around when someone's a few seconds into
  // talking. Only stop once the drop has persisted past a real disconnect.
  useEffect(() => {
    if (cableConnected || !isListening) return;
    const id = setTimeout(stop, 2500);
    return () => clearTimeout(id);
  }, [cableConnected, isListening, stop]);

  const handleClick = useCallback(() => {
    if (isListening) {
      stop();
      return;
    }
    editor.getEditorState().read(() => {
      baseTextRef.current = $getRoot().getTextContent().trim();
    });
    start();
  }, [editor, isListening, start, stop]);

  if (!supported || document.body.dataset.chatMic !== "true") return null;

  const disabled = !cableConnected || isFinalizing;

  return (
    <button
      type="button"
      aria-label={isListening ? "Stop dictation" : "Start dictation"}
      title={isListening ? "Tap to stop" : "Tap to speak"}
      disabled={disabled}
      onClick={handleClick}
      className={`flex shrink-0 items-center justify-center rounded-full transition size-11 ${isListening ? "bg-[var(--cc-danger)] text-white" : ""}`}
    >
      {isListening ? (
        <span className="flex h-4 items-center justify-center gap-0.5" data-testid="mic-waveform">
          {BAR_COEFFICIENTS.map((coef, i) => (
            <span
              key={i}
              className="w-0.5 rounded-full bg-current"
              style={{ height: `${4 + amplitude * 12 * coef}px` }}
            />
          ))}
        </span>
      ) : (
        <svg viewBox="0 0 20 20" fill="currentColor" className="size-5">
          <path d="M10 2a3 3 0 00-3 3v5a3 3 0 006 0V5a3 3 0 00-3-3z" />
          <path d="M5.5 9a.5.5 0 00-1 0 5.5 5.5 0 004.75 5.45v1.55H7a.5.5 0 000 1h6a.5.5 0 000-1h-2.25v-1.55A5.5 5.5 0 0016.5 9a.5.5 0 00-1 0 4.5 4.5 0 01-9 0z" />
        </svg>
      )}
    </button>
  );
}
