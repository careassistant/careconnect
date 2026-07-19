import { render, screen, act } from "@testing-library/react";
import { WaveformStrip } from "../WaveformStrip";

describe("WaveformStrip", () => {
  beforeEach(() => {
    jest.useFakeTimers();
  });

  afterEach(() => {
    jest.useRealTimers();
  });

  it("renders the strip container", () => {
    render(<WaveformStrip amplitude={0} />);
    expect(screen.getByTestId("waveform-strip")).toBeInTheDocument();
  });

  it("accumulates one sample bar per interval tick", () => {
    render(<WaveformStrip amplitude={0.5} />);
    act(() => jest.advanceTimersByTime(300));
    const bars = screen.getByTestId("waveform-strip").querySelectorAll("span");
    expect(bars.length).toBe(3);
  });

  it("caps the history at 48 samples", () => {
    render(<WaveformStrip amplitude={0.5} />);
    act(() => jest.advanceTimersByTime(6000));
    const bars = screen.getByTestId("waveform-strip").querySelectorAll("span");
    expect(bars.length).toBe(48);
  });

  it("scales bar height with amplitude", () => {
    const { rerender } = render(<WaveformStrip amplitude={0} />);
    act(() => jest.advanceTimersByTime(100));
    rerender(<WaveformStrip amplitude={1} />);
    act(() => jest.advanceTimersByTime(100));
    const bars = screen.getByTestId("waveform-strip").querySelectorAll("span");
    expect(bars[0].style.height).toBe("2px");
    expect(bars[1].style.height).toBe("16px");
  });

  it("stops sampling and dims while paused", () => {
    const { rerender } = render(<WaveformStrip amplitude={0.5} />);
    act(() => jest.advanceTimersByTime(200));
    rerender(<WaveformStrip amplitude={0.5} paused />);
    act(() => jest.advanceTimersByTime(500));
    const strip = screen.getByTestId("waveform-strip");
    expect(strip.querySelectorAll("span").length).toBe(2);
    expect(strip.className).toContain("opacity-50");
  });
});
