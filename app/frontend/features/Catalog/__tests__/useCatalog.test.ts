import { renderHook } from "@testing-library/react";
import { useIsAdmin, useSwitchOrganization } from "@/features/Catalog/useCatalog";

jest.mock("@tanstack/react-query", () => ({
  ...jest.requireActual("@tanstack/react-query"),
  useQuery: jest.fn(),
  useMutation: jest.fn(),
  useQueryClient: jest.fn(() => ({ invalidateQueries: jest.fn() })),
}));

jest.mock("@/lib/apiFetch", () => ({ apiFetch: jest.fn().mockResolvedValue(null) }));

const { useQuery, useMutation } = require("@tanstack/react-query");
const { apiFetch } = require("@/lib/apiFetch");

function meData(roles: string[], current = true) {
  return {
    data: {
      id: 1,
      name: "Tester",
      organizations: [{ id: "AO1", current, roles, organization: "Test Org" }],
    },
  };
}

describe("useIsAdmin", () => {
  it("returns true when current org has owner role", () => {
    useQuery.mockReturnValue(meData(["owner"]));
    const { result } = renderHook(() => useIsAdmin());
    expect(result.current).toBe(true);
  });

  it("returns true when current org has admin role", () => {
    useQuery.mockReturnValue(meData(["admin"]));
    const { result } = renderHook(() => useIsAdmin());
    expect(result.current).toBe(true);
  });

  it("returns true when current org has both admin and user roles", () => {
    useQuery.mockReturnValue(meData(["admin", "user"]));
    const { result } = renderHook(() => useIsAdmin());
    expect(result.current).toBe(true);
  });

  it("returns false when current org has only user role", () => {
    useQuery.mockReturnValue(meData(["user"]));
    const { result } = renderHook(() => useIsAdmin());
    expect(result.current).toBe(false);
  });

  it("returns false when no organization is marked current", () => {
    useQuery.mockReturnValue(meData(["owner"], false));
    const { result } = renderHook(() => useIsAdmin());
    expect(result.current).toBe(false);
  });

  it("returns false when organizations array is empty", () => {
    useQuery.mockReturnValue({ data: { id: 1, name: "Tester", organizations: [] } });
    const { result } = renderHook(() => useIsAdmin());
    expect(result.current).toBe(false);
  });

  it("returns false while data is loading", () => {
    useQuery.mockReturnValue({ data: undefined });
    const { result } = renderHook(() => useIsAdmin());
    expect(result.current).toBe(false);
  });
});

describe("useSwitchOrganization", () => {
  let mutationFn: (id: string) => Promise<unknown>;

  beforeEach(() => {
    jest.clearAllMocks();
    useMutation.mockImplementation(({ mutationFn: fn }: any) => {
      mutationFn = fn;
      return { mutate: jest.fn(), isPending: false };
    });
  });

  it("calls apiFetch with PATCH to /api/me with the org id", async () => {
    renderHook(() => useSwitchOrganization());
    await mutationFn("AO123");
    expect(apiFetch).toHaveBeenCalledWith("/api/me", {
      method: "PATCH",
      body: JSON.stringify({ op: "switch", id: "AO123" }),
    });
  });
});
