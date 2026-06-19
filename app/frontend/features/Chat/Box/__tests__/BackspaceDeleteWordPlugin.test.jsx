import { render, act } from "@testing-library/react";
import { LexicalComposer } from "@lexical/react/LexicalComposer";
import { mockEditor } from "@lexical/react/LexicalComposerContext";
import { BackspaceDeleteWordPlugin } from "../BackspaceDeleteWordPlugin";

function renderPlugin() {
  return render(
    <LexicalComposer initialConfig={{ namespace: "test", onError: () => {} }}>
      <BackspaceDeleteWordPlugin />
    </LexicalComposer>,
  );
}

function triggerBackspace() {
  const handler = mockEditor.registeredCommands.get("KEY_BACKSPACE_COMMAND");
  const event = { preventDefault: jest.fn() };
  let result;
  act(() => {
    result = handler(event);
  });
  return { result, event };
}

describe("BackspaceDeleteWordPlugin", () => {
  beforeEach(() => {
    jest.clearAllMocks();
    mockEditor.registeredCommands.clear();
  });

  it("registers the KEY_BACKSPACE_COMMAND handler on mount", () => {
    renderPlugin();
    expect(mockEditor.registeredCommands.has("KEY_BACKSPACE_COMMAND")).toBe(true);
  });

  describe("with a collapsed cursor (no text selected)", () => {
    beforeEach(() => {
      const { $getSelection, $isRangeSelection } = require("lexical");
      const mockSelection = { isCollapsed: () => true, deleteWord: jest.fn() };
      $getSelection.mockReturnValue(mockSelection);
      $isRangeSelection.mockReturnValue(true);
    });

    it("deletes the whole word behind the cursor", () => {
      const { $getSelection } = require("lexical");
      renderPlugin();
      triggerBackspace();
      expect($getSelection().deleteWord).toHaveBeenCalledWith(true);
    });

    it("prevents the native backspace event", () => {
      renderPlugin();
      const { event } = triggerBackspace();
      expect(event.preventDefault).toHaveBeenCalled();
    });

    it("marks the event as handled", () => {
      renderPlugin();
      const { result } = triggerBackspace();
      expect(result).toBe(true);
    });
  });

  describe("with a text range selected", () => {
    beforeEach(() => {
      const { $getSelection, $isRangeSelection } = require("lexical");
      const mockSelection = { isCollapsed: () => false, deleteWord: jest.fn() };
      $getSelection.mockReturnValue(mockSelection);
      $isRangeSelection.mockReturnValue(true);
    });

    it("does not call deleteWord — lets Lexical handle the selection deletion", () => {
      const { $getSelection } = require("lexical");
      renderPlugin();
      triggerBackspace();
      expect($getSelection().deleteWord).not.toHaveBeenCalled();
    });

    it("does not handle the event so default behaviour applies", () => {
      renderPlugin();
      const { result } = triggerBackspace();
      expect(result).toBe(false);
    });
  });

  describe("when there is no selection at all", () => {
    beforeEach(() => {
      const { $getSelection, $isRangeSelection } = require("lexical");
      $getSelection.mockReturnValue(null);
      $isRangeSelection.mockReturnValue(false);
    });

    it("does not handle the event", () => {
      renderPlugin();
      const { result } = triggerBackspace();
      expect(result).toBe(false);
    });
  });
});
