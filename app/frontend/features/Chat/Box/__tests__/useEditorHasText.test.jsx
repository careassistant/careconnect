import { act, renderHook } from "@testing-library/react";
import { mockEditor } from "@lexical/react/LexicalComposerContext";
import { useEditorHasText } from "../useEditorHasText";

function seedText(text) {
  const { $getRoot } = require("lexical");
  $getRoot.mockReturnValue({
    getTextContent: jest.fn(() => text),
    clear: jest.fn(),
    append: jest.fn(),
  });
}

function flushLatestListener() {
  const listener =
    mockEditor.updateListeners[mockEditor.updateListeners.length - 1];
  act(() => {
    listener({ editorState: { read: (fn) => fn() } });
  });
}

describe("useEditorHasText", () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

  it("returns false initially", () => {
    seedText("");
    const { result } = renderHook(() => useEditorHasText());
    expect(result.current).toBe(false);
  });

  it("returns true when editor has non-whitespace text", () => {
    seedText("hello");
    const { result } = renderHook(() => useEditorHasText());
    flushLatestListener();
    expect(result.current).toBe(true);
  });

  it("returns false for whitespace-only content", () => {
    seedText("   \n  ");
    const { result } = renderHook(() => useEditorHasText());
    flushLatestListener();
    expect(result.current).toBe(false);
  });

  it("registers an update listener on mount", () => {
    seedText("");
    renderHook(() => useEditorHasText());
    expect(mockEditor.registerUpdateListener).toHaveBeenCalled();
  });
});
