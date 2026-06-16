import { renderHook, act } from "@testing-library/react";
import { useWebauthn } from "../useWebauthn";

function makeArrayBuffer(size = 8) {
  return new Uint8Array(size).buffer;
}

describe("useWebauthn", () => {
  let originalCredentials;

  beforeEach(() => {
    originalCredentials = navigator.credentials;
    global.fetch = jest.fn();
    document.head.innerHTML =
      '<meta name="csrf-token" content="test-csrf-token">';
  });

  afterEach(() => {
    Object.defineProperty(navigator, "credentials", {
      value: originalCredentials,
      configurable: true,
    });
    jest.restoreAllMocks();
  });

  describe("isSupported", () => {
    it("is false when PublicKeyCredential is undefined", () => {
      const original = global.PublicKeyCredential;
      delete global.PublicKeyCredential;

      const { result } = renderHook(() => useWebauthn());
      expect(result.current.isSupported).toBe(false);

      global.PublicKeyCredential = original;
    });

    it("is true when PublicKeyCredential is defined", () => {
      global.PublicKeyCredential = class {};
      const { result } = renderHook(() => useWebauthn());
      expect(result.current.isSupported).toBe(true);
    });
  });

  describe("register", () => {
    const makeMockOptions = () => ({
      challenge: "Y2hhbGxlbmdl",
      user: { id: "dXNlcklk", name: "test@example.com", displayName: "test@example.com" },
      rp: { name: "Care Connect", id: "localhost" },
      pubKeyCredParams: [],
    });

    const makeMockCredential = () => ({
      id: "cred_id",
      rawId: makeArrayBuffer(),
      type: "public-key",
      response: {
        attestationObject: makeArrayBuffer(),
        clientDataJSON: makeArrayBuffer(),
      },
    });

    it("calls navigator.credentials.create with publicKey options derived from server response", async () => {
      const mockOptions = makeMockOptions();
      const mockCredential = makeMockCredential();

      global.fetch = jest
        .fn()
        .mockResolvedValueOnce({ json: () => Promise.resolve(mockOptions) })
        .mockResolvedValueOnce({ ok: true, json: () => Promise.resolve({ status: "ok" }) });

      Object.defineProperty(navigator, "credentials", {
        value: { create: jest.fn().mockResolvedValue(mockCredential) },
        configurable: true,
      });

      const { result } = renderHook(() => useWebauthn());
      await act(async () => {
        await result.current.register("iPhone 15");
      });

      expect(navigator.credentials.create).toHaveBeenCalledWith(
        expect.objectContaining({
          publicKey: expect.objectContaining({
            rp: mockOptions.rp,
          }),
        })
      );
    });

    it("returns true on success", async () => {
      const mockOptions = makeMockOptions();
      const mockCredential = makeMockCredential();

      global.fetch = jest
        .fn()
        .mockResolvedValueOnce({ json: () => Promise.resolve(mockOptions) })
        .mockResolvedValueOnce({ ok: true, json: () => Promise.resolve({ status: "ok" }) });

      Object.defineProperty(navigator, "credentials", {
        value: { create: jest.fn().mockResolvedValue(mockCredential) },
        configurable: true,
      });

      const { result } = renderHook(() => useWebauthn());
      let returnValue;
      await act(async () => {
        returnValue = await result.current.register();
      });

      expect(returnValue).toBe(true);
    });

    it("sets error state on server failure and returns false", async () => {
      const mockOptions = makeMockOptions();
      const mockCredential = makeMockCredential();

      global.fetch = jest
        .fn()
        .mockResolvedValueOnce({ json: () => Promise.resolve(mockOptions) })
        .mockResolvedValueOnce({
          ok: false,
          json: () => Promise.resolve({ error: "Verification failed" }),
        });

      Object.defineProperty(navigator, "credentials", {
        value: { create: jest.fn().mockResolvedValue(mockCredential) },
        configurable: true,
      });

      const { result } = renderHook(() => useWebauthn());
      let returnValue;
      await act(async () => {
        returnValue = await result.current.register();
      });

      expect(result.current.error).toBe("Verification failed");
      expect(returnValue).toBe(false);
    });

    it("sets loading to true during request and false after completion", async () => {
      const mockOptions = makeMockOptions();

      let resolveOptions;
      const optionsPromise = new Promise((res) => { resolveOptions = res; });

      global.fetch = jest.fn().mockReturnValueOnce(
        optionsPromise.then(() => ({
          json: () => Promise.resolve(mockOptions),
        }))
      );

      const notAllowed = new Error("cancelled");
      notAllowed.name = "NotAllowedError";
      Object.defineProperty(navigator, "credentials", {
        value: { create: jest.fn().mockRejectedValue(notAllowed) },
        configurable: true,
      });

      const { result } = renderHook(() => useWebauthn());

      act(() => { result.current.register(); });
      expect(result.current.loading).toBe(true);

      await act(async () => { resolveOptions(); });
      expect(result.current.loading).toBe(false);
    });
  });

  describe("authenticate", () => {
    const makeMockOptions = () => ({ challenge: "Y2hhbGxlbmdl" });

    const makeMockCredential = () => ({
      id: "cred_id",
      rawId: makeArrayBuffer(),
      type: "public-key",
      response: {
        authenticatorData: makeArrayBuffer(),
        clientDataJSON: makeArrayBuffer(),
        signature: makeArrayBuffer(),
        userHandle: null,
      },
    });

    it("calls navigator.credentials.get with publicKey options", async () => {
      const mockOptions = makeMockOptions();
      const mockCredential = makeMockCredential();

      global.fetch = jest
        .fn()
        .mockResolvedValueOnce({ json: () => Promise.resolve(mockOptions) })
        .mockResolvedValueOnce({ ok: true, json: () => Promise.resolve({ redirect_to: "/app" }) });

      Object.defineProperty(navigator, "credentials", {
        value: { get: jest.fn().mockResolvedValue(mockCredential) },
        configurable: true,
      });

      const { result } = renderHook(() => useWebauthn());
      await act(async () => {
        await result.current.authenticate();
      });

      expect(navigator.credentials.get).toHaveBeenCalledWith(
        expect.objectContaining({ publicKey: expect.any(Object) })
      );
    });

    it("returns true on success after posting credential", async () => {
      const mockOptions = makeMockOptions();
      const mockCredential = makeMockCredential();

      global.fetch = jest
        .fn()
        .mockResolvedValueOnce({ json: () => Promise.resolve(mockOptions) })
        .mockResolvedValueOnce({ ok: true, json: () => Promise.resolve({ redirect_to: "/app" }) });

      Object.defineProperty(navigator, "credentials", {
        value: { get: jest.fn().mockResolvedValue(mockCredential) },
        configurable: true,
      });

      // Mock console.error to suppress jsdom navigation error
      const originalError = console.error;
      console.error = jest.fn();

      const { result } = renderHook(() => useWebauthn());
      let returnValue;
      await act(async () => {
        returnValue = await result.current.authenticate();
      });

      console.error = originalError;

      expect(returnValue).toBe(true);
    });

    it("sets error state when server returns failure", async () => {
      const mockOptions = makeMockOptions();
      const mockCredential = makeMockCredential();

      global.fetch = jest
        .fn()
        .mockResolvedValueOnce({ json: () => Promise.resolve(mockOptions) })
        .mockResolvedValueOnce({
          ok: false,
          json: () => Promise.resolve({ error: "Not recognised" }),
        });

      Object.defineProperty(navigator, "credentials", {
        value: { get: jest.fn().mockResolvedValue(mockCredential) },
        configurable: true,
      });

      const { result } = renderHook(() => useWebauthn());
      await act(async () => {
        await result.current.authenticate();
      });

      expect(result.current.error).toBe("Not recognised");
    });

    it("does not set error state when user cancels (NotAllowedError)", async () => {
      const mockOptions = makeMockOptions();

      global.fetch = jest
        .fn()
        .mockResolvedValueOnce({ json: () => Promise.resolve(mockOptions) });

      const notAllowed = new Error("User cancelled");
      notAllowed.name = "NotAllowedError";
      Object.defineProperty(navigator, "credentials", {
        value: { get: jest.fn().mockRejectedValue(notAllowed) },
        configurable: true,
      });

      const { result } = renderHook(() => useWebauthn());
      await act(async () => {
        await result.current.authenticate();
      });

      expect(result.current.error).toBeNull();
    });
  });
});
