import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { CustomerInvoiceList } from "../CustomerInvoiceList";

function renderList() {
  const queryClient = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  });
  return render(
    <QueryClientProvider client={queryClient}>
      <CustomerInvoiceList customerId="C-1" />
    </QueryClientProvider>,
  );
}

describe("CustomerInvoiceList", () => {
  it("shows an empty state with no invoices", async () => {
    global.fetch = jest
      .fn()
      .mockResolvedValue({ ok: true, status: 200, json: async () => [] });
    renderList();
    expect(await screen.findByText(/no invoices yet/i)).toBeInTheDocument();
  });

  it("lists invoices and loads the next page on click", async () => {
    const page1 = [
      {
        id: "I-1",
        receipt_number: "INV-0002",
        status: "paid",
        total: { cents: 120000, currency_iso: "PHP" },
        created_at: "2026-07-10T00:00:00Z",
      },
    ];
    const page2 = [
      {
        id: "I-2",
        receipt_number: "INV-0001",
        status: "paid",
        total: { cents: 80000, currency_iso: "PHP" },
        created_at: "2026-06-28T00:00:00Z",
      },
    ];
    global.fetch = jest
      .fn()
      .mockResolvedValueOnce({ ok: true, status: 200, json: async () => page1 })
      .mockResolvedValueOnce({
        ok: true,
        status: 200,
        json: async () => page2,
      });

    renderList();
    expect(await screen.findByText("INV-0002")).toBeInTheDocument();

    const user = userEvent.setup();
    await user.click(screen.getByRole("button", { name: /load more/i }));

    await waitFor(() =>
      expect(screen.getByText("INV-0001")).toBeInTheDocument(),
    );
  });
});
