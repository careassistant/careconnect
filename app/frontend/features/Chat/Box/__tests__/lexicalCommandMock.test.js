import { mockEditor } from "@lexical/react/LexicalComposerContext";

describe("shared Lexical mock — multi-handler command dispatch", () => {
  beforeEach(() => {
    mockEditor.registeredCommands.clear();
  });

  it("dispatches to handlers in descending priority order", () => {
    const calls = [];
    mockEditor.registerCommand("TEST_COMMAND", () => { calls.push("low"); return false; }, 1);
    mockEditor.registerCommand("TEST_COMMAND", () => { calls.push("high"); return false; }, 3);

    const dispatch = mockEditor.registeredCommands.get("TEST_COMMAND");
    const result = dispatch({});

    expect(calls).toEqual(["high", "low"]);
    expect(result).toBe(false);
  });

  it("stops calling further handlers once one returns true", () => {
    const calls = [];
    mockEditor.registerCommand("TEST_COMMAND", () => { calls.push("high"); return true; }, 3);
    mockEditor.registerCommand("TEST_COMMAND", () => { calls.push("low"); return false; }, 1);

    const dispatch = mockEditor.registeredCommands.get("TEST_COMMAND");
    const result = dispatch({});

    expect(calls).toEqual(["high"]);
    expect(result).toBe(true);
  });

  it("removes only its own handler when unregistered, leaving others intact", () => {
    const calls = [];
    const unregisterA = mockEditor.registerCommand("TEST_COMMAND", () => { calls.push("a"); return false; }, 2);
    mockEditor.registerCommand("TEST_COMMAND", () => { calls.push("b"); return false; }, 1);

    unregisterA();

    const dispatch = mockEditor.registeredCommands.get("TEST_COMMAND");
    dispatch({});

    expect(calls).toEqual(["b"]);
  });

  it("deletes the map entry entirely once the last handler for a command unregisters", () => {
    const unregister = mockEditor.registerCommand("TEST_COMMAND", () => true, 0);
    expect(mockEditor.registeredCommands.has("TEST_COMMAND")).toBe(true);

    unregister();

    expect(mockEditor.registeredCommands.has("TEST_COMMAND")).toBe(false);
  });
});
