import { useCallback, useEffect, useRef } from "react";
import { $getRoot } from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { selectSuggestion } from "./suggestionUtils";
import { useSpeechToText } from "./useSpeechToText";
import { useCareApp } from "@/features/Chat/CareAppContext";

// Owns the dictation session for the composer. Lives at Pill level (not in
// MicButton) because the toolbar row swaps its children while recording —
// the component that owns this state must survive that swap.
export function useDictation({ onError = () => {} } = {}) {
  const [editor] = useLexicalComposerContext();
  const { cableConnected } = useCareApp();
  const baseTextRef = useRef("");

  const handleTranscriptChange = useCallback(
    (transcript) => {
      const base = baseTextRef.current;
      const combined =
        base && transcript ? `${base} ${transcript}` : base || transcript;
      selectSuggestion(editor, combined);
    },
    [editor],
  );

  const {
    supported,
    isListening,
    isFinalizing,
    amplitude,
    start: startRecording,
    stop,
    cancel,
  } = useSpeechToText({ onTranscriptChange: handleTranscriptChange, onError });

  // Release the mic if the cable drops mid-session. Debounced rather than
  // immediate: ActionCable's ConnectionMonitor can force a reconnect (a
  // real, brief cableConnected false -> true blip) if the main thread is
  // busy running Whisper inference for longer than its stale-ping
  // threshold. Stopping on that leading edge would kill dictation on a
  // connection that was about to recover on its own. A graceful stop()
  // still runs one final transcription pass so dictated words remain in
  // the input for review once the connection returns.
  // Keyed on the disconnect event only — reading stop through a ref keeps
  // the 2.5s timer from restarting when stop's identity changes mid-render
  // (it derives from the consumer's onError; an unstable onError would
  // otherwise reset the timer every amplitude frame and defeat it).
  const stopRef = useRef(stop);
  stopRef.current = stop;
  useEffect(() => {
    if (cableConnected || !isListening) return;
    const id = setTimeout(() => stopRef.current(), 2500);
    return () => clearTimeout(id);
  }, [cableConnected, isListening]);

  const start = useCallback(() => {
    editor.getEditorState().read(() => {
      baseTextRef.current = $getRoot().getTextContent().trim();
    });
    startRecording();
  }, [editor, startRecording]);

  // Raw cancel (no text restore) goes to ClearButton — it clears the
  // editor itself right after, so restoring base text there would
  // resurrect text into the editor it just cleared. The ✕ button uses
  // discard, which does restore: the raw cancel only suppresses future
  // transcript writes, and interim text already streamed into the editor
  // would otherwise remain.
  const discard = useCallback(() => {
    cancel();
    selectSuggestion(editor, baseTextRef.current);
  }, [cancel, editor]);

  return {
    supported,
    dictating: isListening || isFinalizing,
    finalizing: isFinalizing,
    amplitude,
    start,
    stop,
    cancel,
    discard,
  };
}
