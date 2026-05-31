import { Button } from "@/components/catalyst/button";
import { formatMoney } from "@/features/Chat/moneyUtils";

export function CashierBar({ cashier, onCheckOut }) {
  return (
    <div className="sticky mt-5 top-1 z-10 flex items-center justify-between gap-3 rounded-lg border border-zinc-200 bg-zinc-50 px-4 py-2 text-sm dark:border-zinc-700 dark:bg-zinc-800">
      <span className="flex items-center gap-2">
        <span aria-hidden>🟢</span>
        <span className="font-medium">Open</span>
        <span className="text-zinc-500">·</span>
        <span>{cashier.name}</span>
        {/* <span className="text-zinc-500">·</span> */}
        {/* <span>{formatMoney(cashier.opening_cash)}</span> */}
      </span>
      <Button plain onClick={onCheckOut}>
        Check Out
      </Button>
    </div>
  );
}
