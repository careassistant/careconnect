import { act, render } from "@testing-library/react";
import { mockEditor } from "@lexical/react/LexicalComposerContext";
import { CommitLinePlugin } from "../CommitLinePlugin";

function seedText(text) {
  const { $getRoot } = require("lexical");
  $getRoot.mockReturnValue({
    getTextContent: jest.fn(() => text),
    clear: jest.fn(),
    append: jest.fn(),
  });
}

function pressEnter(eventProps = {}) {
  const handler = mockEditor.registeredCommands.get("KEY_ENTER_COMMAND");
  let result;
  act(() => {
    result = handler({ preventDefault: jest.fn(), ...eventProps });
  });
  return result;
}

describe("CommitLinePlugin", () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

  it("commits the active line's text on Shift+Enter", () => {
    const onCommitLine = jest.fn();
    seedText("show customers");
    render(<CommitLinePlugin onCommitLine={onCommitLine} />);

    pressEnter({ shiftKey: true });

    expect(onCommitLine).toHaveBeenCalledWith("show customers");
  });

  it("clears the editor after committing", () => {
    const { $getRoot } = require("lexical");
    seedText("show customers");
    render(<CommitLinePlugin onCommitLine={jest.fn()} />);

    pressEnter({ shiftKey: true });

    expect($getRoot().clear).toHaveBeenCalled();
    expect($getRoot().append).toHaveBeenCalled();
  });

  it("does not commit on Shift+Enter when the active line is empty", () => {
    const onCommitLine = jest.fn();
    seedText("   ");
    render(<CommitLinePlugin onCommitLine={onCommitLine} />);

    const result = pressEnter({ shiftKey: true });

    expect(onCommitLine).not.toHaveBeenCalled();
    expect(result).toBe(true);
  });

  it("does not intercept plain Enter — falls through", () => {
    const onCommitLine = jest.fn();
    seedText("show customers");
    render(<CommitLinePlugin onCommitLine={onCommitLine} />);

    const result = pressEnter({ shiftKey: false });

    expect(onCommitLine).not.toHaveBeenCalled();
    expect(result).toBe(false);
  });
});
