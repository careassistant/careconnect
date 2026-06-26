import { render, screen } from "@testing-library/react";
import { PayoutDetail } from "../PayoutDetail";
import type { PayoutDetail as PayoutDetailData } from "../usePayoutDetail";

const PHP = (cents: number) => ({ cents, currency_iso: "PHP" });

const DETAIL: PayoutDetailData = {
  receipt: "INV-2026-0142",
  hashid: "Iabc",
  date: "2026-06-24T03:00:00Z",
  amount: PHP(150000),
  method: "cash",
  status: "paid",
  provider: { code: "P-ABC", name: "Jane Doe" },
  settled: [
    { commission_code: "C-901", date: "2026-06-02", earned: PHP(50000), allocated: PHP(50000), coverage: "full" },
    { commission_code: "C-912", date: "2026-06-04", earned: PHP(50000), allocated: PHP(45000), coverage: "partial" },
  ],
};

describe("PayoutDetail", () => {
  it("renders the amount and method", () => {
    render(<PayoutDetail detail={DETAIL} />);
    expect(screen.getByText("₱1,500.00")).toBeInTheDocument();
    expect(screen.getByText("cash")).toBeInTheDocument();
  });

  it("lists each settled commission with its coverage", () => {
    render(<PayoutDetail detail={DETAIL} />);
    expect(screen.getByText(/C-901 · 2026-06-02/)).toBeInTheDocument();
    expect(screen.getByText("full")).toBeInTheDocument();
    expect(screen.getByText("partial")).toBeInTheDocument();
  });
});
