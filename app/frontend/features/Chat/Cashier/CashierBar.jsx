import { Button } from "@/components/catalyst/button";
import { formatMoney } from "@/features/Chat/moneyUtils";

export function CashierBar({ cashier, onCheckOut }) {
  return (
    <div className="sticky top-0 z-10 bg-zinc-50/70 backdrop-blur-md dark:bg-zinc-900/70 pt-2">
      <div className="mt-3 flex items-center justify-between gap-3 rounded-lg border border-zinc-200 bg-zinc-100 px-4 py-2 text-sm dark:border-zinc-700 dark:bg-zinc-950">
        <span className="flex items-center gap-2">
          {/* <span aria-hidden> */}
          {/* </span> */}
          <svg className="size-5 shrink-0" viewBox="0 0 64 64" fill="none" xmlns="http://www.w3.org/2000/svg">
            <rect x="14" y="24" width="36" height="24" rx="3" stroke="currentColor" stroke-width="4"/>
            <rect x="20" y="14" width="18" height="10" rx="2" stroke="currentColor" stroke-width="4"/>
            <rect x="22" y="30" width="20" height="6" rx="1" fill="currentColor"/>
            <path d="M14 48H50V54H14V48Z" fill="currentColor"/>
          </svg>
          <span className="font-medium">Open</span>
          <span className="text-zinc-500">·</span>
          <span className="whitespace-nowrap">{cashier.name}</span>
          <span className="text-zinc-500">·</span>
          <span>{formatMoney(cashier.orders_total)}</span>
        </span>
        <Button plain onClick={onCheckOut}>
          Check Out
        </Button>
      </div>
    </div>
  );
}
