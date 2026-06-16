import { render, screen, fireEvent, act } from "@testing-library/react";
import { BiometricEnrollmentModal } from "../BiometricEnrollmentModal";

const mockRegister = jest.fn();

jest.mock("../useWebauthn", () => ({
  useWebauthn: () => ({
    isSupported: true,
    loading: false,
    error: null,
    register: mockRegister,
  }),
}));

describe("BiometricEnrollmentModal", () => {
  beforeEach(() => {
    localStorage.clear();
    mockRegister.mockReset();
    mockRegister.mockResolvedValue(true);
    document.body.dataset.biometricPrompt = "true";
    document.body.dataset.accountId = "42";
  });

  afterEach(() => {
    delete document.body.dataset.biometricPrompt;
    delete document.body.dataset.accountId;
  });

  it("renders the modal when biometric-prompt is true and not previously dismissed", async () => {
    await act(async () => render(<BiometricEnrollmentModal />));
    expect(screen.getByRole("dialog")).toBeInTheDocument();
    expect(screen.getByText("Enable biometric login?")).toBeInTheDocument();
  });

  it("does not render when biometric-prompt is false", async () => {
    document.body.dataset.biometricPrompt = "false";
    await act(async () => render(<BiometricEnrollmentModal />));
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
  });

  it("does not render when biometric-prompt is empty string", async () => {
    document.body.dataset.biometricPrompt = "";
    await act(async () => render(<BiometricEnrollmentModal />));
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
  });

  it("does not render when the device was previously dismissed", async () => {
    localStorage.setItem("biometric_dismissed_42", "1");
    await act(async () => render(<BiometricEnrollmentModal />));
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
  });

  it("closes and sets localStorage key when Not now is clicked", async () => {
    await act(async () => render(<BiometricEnrollmentModal />));
    fireEvent.click(screen.getByText("Not now"));
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
    expect(localStorage.getItem("biometric_dismissed_42")).toBe("1");
  });

  it("closes when Escape is pressed", async () => {
    await act(async () => render(<BiometricEnrollmentModal />));
    fireEvent.keyDown(document.activeElement || document.body, { key: "Escape", code: "Escape" });
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
    expect(localStorage.getItem("biometric_dismissed_42")).toBe("1");
  });

  it("calls register and closes the modal on Enable", async () => {
    await act(async () => render(<BiometricEnrollmentModal />));
    await act(async () => {
      fireEvent.click(screen.getByText("Enable"));
    });
    expect(mockRegister).toHaveBeenCalledTimes(1);
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
  });

  it("stays open when register fails", async () => {
    mockRegister.mockResolvedValue(false);
    await act(async () => render(<BiometricEnrollmentModal />));
    await act(async () => {
      fireEvent.click(screen.getByText("Enable"));
    });
    expect(mockRegister).toHaveBeenCalledTimes(1);
    expect(screen.getByRole("dialog")).toBeInTheDocument();
  });

  it("shows error message when register fails", async () => {
    const useWebauthnModule = require("../useWebauthn");
    const original = useWebauthnModule.useWebauthn;
    useWebauthnModule.useWebauthn = () => ({
      isSupported: true,
      loading: false,
      error: "Setup failed",
      register: jest.fn().mockResolvedValue(false),
    });

    await act(async () => render(<BiometricEnrollmentModal />));
    expect(screen.getByText("Setup failed")).toBeInTheDocument();

    useWebauthnModule.useWebauthn = original;
  });

  it("does not prompt when device is unsupported", async () => {
    const useWebauthnModule = require("../useWebauthn");
    const original = useWebauthnModule.useWebauthn;
    useWebauthnModule.useWebauthn = () => ({
      isSupported: false,
      loading: false,
      error: null,
      register: jest.fn(),
    });

    await act(async () => render(<BiometricEnrollmentModal />));
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();

    useWebauthnModule.useWebauthn = original;
  });
});
