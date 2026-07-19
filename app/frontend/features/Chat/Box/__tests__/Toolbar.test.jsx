import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { Toolbar } from "../Toolbar";
import { HoldStateProvider } from "../HoldStateContext";

let mockCableConnected = true;
jest.mock("../../CareAppContext", () => ({
  useCareApp: () => ({ cableConnected: mockCableConnected }),
}));

function makeDictation(overrides = {}) {
  return {
    supported: true,
    dictating: false,
    finalizing: false,
    amplitude: 0,
    start: jest.fn(),
    stop: jest.fn(),
    cancel: jest.fn(),
    discard: jest.fn(),
    ...overrides,
  };
}

function renderToolbar(dictation = makeDictation(), props = {}) {
  return render(
    <HoldStateProvider>
      <Toolbar
        dictation={dictation}
        isTouch={false}
        committedLines={[]}
        onSubmit={jest.fn()}
        onSubmitted={jest.fn()}
        {...props}
      />
    </HoldStateProvider>,
  );
}

describe("Toolbar", () => {
  beforeEach(() => {
    jest.clearAllMocks();
    mockCableConnected = true;
    document.body.dataset.chatMic = "true";
  });

  it("renders mic and send in normal mode", () => {
    renderToolbar();
    expect(
      screen.getByRole("button", { name: /start dictation/i }),
    ).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /send/i })).toBeInTheDocument();
    expect(screen.queryByTestId("waveform-strip")).not.toBeInTheDocument();
  });

  it("starts dictation when the mic is pressed", async () => {
    const dictation = makeDictation();
    renderToolbar(dictation);
    await userEvent.click(
      screen.getByRole("button", { name: /start dictation/i }),
    );
    expect(dictation.start).toHaveBeenCalledTimes(1);
  });

  it("disables the mic while the cable is disconnected", () => {
    mockCableConnected = false;
    renderToolbar();
    expect(
      screen.getByRole("button", { name: /start dictation/i }),
    ).toBeDisabled();
  });

  it("swaps to waveform + discard/accept while dictating", () => {
    renderToolbar(makeDictation({ dictating: true }));
    expect(screen.getByTestId("waveform-strip")).toBeInTheDocument();
    expect(
      screen.getByRole("button", { name: /discard dictation/i }),
    ).toBeInTheDocument();
    expect(
      screen.getByRole("button", { name: /accept dictation/i }),
    ).toBeInTheDocument();
    expect(
      screen.queryByRole("button", { name: /start dictation/i }),
    ).not.toBeInTheDocument();
    expect(
      screen.queryByRole("button", { name: /^send$/i }),
    ).not.toBeInTheDocument();
  });

  it("accept calls stop()", async () => {
    const dictation = makeDictation({ dictating: true });
    renderToolbar(dictation);
    await userEvent.click(
      screen.getByRole("button", { name: /accept dictation/i }),
    );
    expect(dictation.stop).toHaveBeenCalledTimes(1);
  });

  it("discard calls discard()", async () => {
    const dictation = makeDictation({ dictating: true });
    renderToolbar(dictation);
    await userEvent.click(
      screen.getByRole("button", { name: /discard dictation/i }),
    );
    expect(dictation.discard).toHaveBeenCalledTimes(1);
  });

  it("disables both dictation buttons while finalizing", () => {
    renderToolbar(makeDictation({ dictating: true, finalizing: true }));
    expect(
      screen.getByRole("button", { name: /discard dictation/i }),
    ).toBeDisabled();
    expect(
      screen.getByRole("button", { name: /accept dictation/i }),
    ).toBeDisabled();
  });

  it("renders only send when the mic is unsupported", () => {
    renderToolbar(makeDictation({ supported: false }));
    expect(
      screen.queryByRole("button", { name: /start dictation/i }),
    ).not.toBeInTheDocument();
    expect(screen.getByRole("button", { name: /send/i })).toBeInTheDocument();
  });
});
