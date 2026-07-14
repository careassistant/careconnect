import { render, screen } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { CustomersPage } from "../CustomersPage";

// Mirrors App.tsx:71 (`<Route path="/customers/*" element={<CustomersPage />} />`)
// so CustomersPage's internal relative routes (index/"new"/":id") resolve against
// the same parent match they get in production. Rendering <CustomersPage /> as the
// router root (no wrapping "/customers/*" Route) breaks relative resolution.
function renderAt(path: string) {
  const queryClient = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  });
  return render(
    <QueryClientProvider client={queryClient}>
      <MemoryRouter initialEntries={[path]}>
        <Routes>
          <Route path="/customers/*" element={<CustomersPage />} />
        </Routes>
      </MemoryRouter>
    </QueryClientProvider>,
  );
}

describe("CustomersPage routing", () => {
  beforeEach(() => {
    global.fetch = jest
      .fn()
      .mockResolvedValue({ ok: true, status: 200, json: async () => [] });
  });

  it("renders the customer list at the index route", async () => {
    renderAt("/customers");
    expect(
      await screen.findByRole("heading", { name: "Customers" }),
    ).toBeInTheDocument();
  });

  it("renders the new customer form at /customers/new", async () => {
    renderAt("/customers/new");
    expect(
      await screen.findByRole("heading", { name: "New Customer" }),
    ).toBeInTheDocument();
  });
});
