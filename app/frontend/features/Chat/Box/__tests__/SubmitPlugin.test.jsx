import { act, render } from "@testing-library/react";
import { mockEditor } from "@lexical/react/LexicalComposerContext";
import { SubmitPlugin } from "../SubmitPlugin";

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

describe("SubmitPlugin", () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

  it("submits only the active line when there are no committed lines", () => {
    const onSubmit = jest.fn();
    seedText("show customers");
    render(<SubmitPlugin onSubmit={onSubmit} committedLines={[]} onSubmitted={jest.fn()} />);

    pressEnter();

    expect(onSubmit).toHaveBeenCalledWith("show customers");
  });

  it("joins committed lines with the active line on submit", () => {
    const onSubmit = jest.fn();
    seedText("show customers");
    render(
      <SubmitPlugin
        onSubmit={onSubmit}
        committedLines={["start new customer jerry", "attendance: Alice is late"]}
        onSubmitted={jest.fn()}
      />,
    );

    pressEnter();

    expect(onSubmit).toHaveBeenCalledWith(
      "start new customer jerry\nattendance: Alice is late\nshow customers",
    );
  });

  it("submits committed lines alone when the active line is empty", () => {
    const onSubmit = jest.fn();
    seedText("");
    render(
      <SubmitPlugin
        onSubmit={onSubmit}
        committedLines={["show customers"]}
        onSubmitted={jest.fn()}
      />,
    );

    pressEnter();

    expect(onSubmit).toHaveBeenCalledWith("show customers");
  });

  it("does not submit when both committed lines and the active line are empty", () => {
    const onSubmit = jest.fn();
    seedText("");
    render(<SubmitPlugin onSubmit={onSubmit} committedLines={[]} onSubmitted={jest.fn()} />);

    pressEnter();

    expect(onSubmit).not.toHaveBeenCalled();
  });

  it("calls onSubmitted after a successful submit", () => {
    const onSubmitted = jest.fn();
    seedText("hi");
    render(<SubmitPlugin onSubmit={jest.fn()} committedLines={[]} onSubmitted={onSubmitted} />);

    pressEnter();

    expect(onSubmitted).toHaveBeenCalled();
  });

  it("does not submit on Shift+Enter", () => {
    const onSubmit = jest.fn();
    seedText("hello");
    render(<SubmitPlugin onSubmit={onSubmit} committedLines={[]} onSubmitted={jest.fn()} />);

    const result = pressEnter({ shiftKey: true });

    expect(onSubmit).not.toHaveBeenCalled();
    expect(result).toBe(false);
  });
});
