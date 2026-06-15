import { SIMPLE_SUGGESTIONS, selectSuggestion } from "../suggestionUtils";

describe("SIMPLE_SUGGESTIONS", () => {
  it("is a non-empty array", () => {
    expect(Array.isArray(SIMPLE_SUGGESTIONS)).toBe(true);
    expect(SIMPLE_SUGGESTIONS.length).toBeGreaterThan(0);
  });

  it("every item has a string label and string value", () => {
    SIMPLE_SUGGESTIONS.forEach(({ label, value }) => {
      expect(typeof label).toBe("string");
      expect(typeof value).toBe("string");
    });
  });

  it("includes expected command labels", () => {
    const labels = SIMPLE_SUGGESTIONS.map((s) => s.label);
    expect(labels).toContain("list available professionals");
    expect(labels).toContain("show customers");
    expect(labels).toContain("waiting customers");
    expect(labels).toContain("in-session customers");
  });
});

describe("selectSuggestion", () => {
  let mockEditor;

  beforeEach(() => {
    jest.clearAllMocks();
    mockEditor = { update: jest.fn((fn) => fn()), focus: jest.fn() };
  });

  it("calls editor.update", () => {
    selectSuggestion(mockEditor, "show customers");
    expect(mockEditor.update).toHaveBeenCalled();
  });

  it("calls editor.focus after update", () => {
    selectSuggestion(mockEditor, "show customers");
    expect(mockEditor.focus).toHaveBeenCalled();
  });

  it("clears the editor root before inserting", () => {
    const { $getRoot } = require("lexical");
    const mockClear = jest.fn();
    $getRoot.mockReturnValue({ clear: mockClear, append: jest.fn(), getTextContent: jest.fn(() => "") });
    selectSuggestion(mockEditor, "show customers");
    expect(mockClear).toHaveBeenCalled();
  });

  it("creates a text node with the given text", () => {
    const { $createTextNode } = require("lexical");
    selectSuggestion(mockEditor, "show customers");
    expect($createTextNode).toHaveBeenCalledWith("show customers");
  });

  it("calls selectEnd on the inserted text node", () => {
    const { $createTextNode } = require("lexical");
    const mockSelectEnd = jest.fn();
    $createTextNode.mockReturnValue({ selectEnd: mockSelectEnd });
    selectSuggestion(mockEditor, "show customers");
    expect(mockSelectEnd).toHaveBeenCalled();
  });
});
