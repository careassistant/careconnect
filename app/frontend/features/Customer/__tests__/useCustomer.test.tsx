import { renderHook, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { useCustomerList, useCustomerProfile } from "../useCustomer";

function wrapper({ children }: { children: React.ReactNode }) {
  const queryClient = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  });
  return (
    <QueryClientProvider client={queryClient}>{children}</QueryClientProvider>
  );
}

describe("useCustomer", () => {
  beforeEach(() => {
    global.fetch = jest.fn();
  });

  it("useCustomerList requests the given scope and search query", async () => {
    (global.fetch as jest.Mock).mockResolvedValue({
      ok: true,
      status: 200,
      json: async () => [
        {
          id: "C-1",
          code: "C-1",
          name: "Jane",
          email: null,
          msisdn: null,
          identified: false,
        },
      ],
    });

    const { result } = renderHook(() => useCustomerList("anonymous", "jane"), {
      wrapper,
    });

    await waitFor(() => expect(result.current.isSuccess).toBe(true));
    expect(global.fetch).toHaveBeenCalledWith(
      expect.stringContaining("/api/customers?scope=anonymous&q=jane"),
      expect.any(Object),
    );
    expect(result.current.data?.[0].name).toBe("Jane");
  });

  it("useCustomerProfile fetches a single customer by id", async () => {
    (global.fetch as jest.Mock).mockResolvedValue({
      ok: true,
      status: 200,
      json: async () => ({
        id: "C-1",
        code: "C-1",
        name: "Jane",
        email: "jane@x.com",
        msisdn: null,
        identified: true,
        full_address: "",
        age: null,
        birth_date: null,
      }),
    });

    const { result } = renderHook(() => useCustomerProfile("C-1"), { wrapper });

    await waitFor(() => expect(result.current.isSuccess).toBe(true));
    expect(result.current.data?.name).toBe("Jane");
  });
});
