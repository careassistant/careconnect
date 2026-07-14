import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { CustomerList } from "../CustomerList";

function renderCustomerList() {
  const queryClient = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  });
  return render(
    <QueryClientProvider client={queryClient}>
      <MemoryRouter>
        <CustomerList />
      </MemoryRouter>
    </QueryClientProvider>,
  );
}

describe("CustomerList", () => {
  beforeEach(() => {
    global.fetch = jest.fn().mockResolvedValue({
      ok: true,
      status: 200,
      json: async () => [
        {
          id: "C-1",
          code: "C-1",
          name: "Jane Cruz",
          email: "jane@x.com",
          msisdn: null,
          identified: true,
        },
      ],
    });
  });

  it("shows Identified tab selected by default and lists identified customers", async () => {
    renderCustomerList();

    expect(await screen.findByText("Jane Cruz")).toBeInTheDocument();
    expect(global.fetch).toHaveBeenCalledWith(
      expect.stringContaining("scope=identified"),
      expect.any(Object),
    );
  });

  it("switches to the Anonymous tab on click", async () => {
    renderCustomerList();
    await screen.findByText("Jane Cruz");

    const user = userEvent.setup();
    await user.click(screen.getByRole("button", { name: "Anonymous" }));

    await waitFor(() =>
      expect(global.fetch).toHaveBeenLastCalledWith(
        expect.stringContaining("scope=anonymous"),
        expect.any(Object),
      ),
    );
  });

  it("shows an Edit link only for identified customers", async () => {
    renderCustomerList();
    await screen.findByText("Jane Cruz");

    expect(screen.getByRole("link", { name: "Edit" })).toHaveAttribute(
      "href",
      "/customers/C-1/edit",
    );
  });
});
