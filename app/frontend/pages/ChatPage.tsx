import clsx from "clsx";
import { useCallback } from "react";
import { Outlet, useOutlet } from "react-router-dom";
import { Chat } from "@/features/Chat";
import { useCareApp } from "@/features/Chat/CareAppContext";
import { CheckinCard } from "@/features/Chat/Cashier/CheckinCard";
import { RightRail } from "@/features/Chat/RightRail";
import { Dialog, DialogBody, DialogTitle } from "@/components/catalyst/dialog";

export function ChatPage() {
  const outlet = useOutlet();
  const { account, cashier, currency, perform } = useCareApp();

  const onCheckin = useCallback(
    (opening_cash_cents: number) => perform("checkin", { opening_cash_cents }),
    [perform],
  );

  const showCheckin = account && !cashier;

  if (!account) {
    return (
      <Dialog open size="sm" onClose={() => {}}>
        <DialogTitle>Connecting…</DialogTitle>
        <DialogBody>
          <div className="flex items-center gap-3 text-zinc-500 dark:text-zinc-400">
            <svg className="animate-spin h-5 w-5 shrink-0" xmlns="http://www.w3.org/2000/svg" fill="none" viewBox="0 0 24 24">
              <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
              <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4z" />
            </svg>
            <span className="text-sm">Establishing connection, please wait…</span>
          </div>
        </DialogBody>
      </Dialog>
    );
  }

  return (
    <article className="flex flex-col pr-14">
      {showCheckin && (
        <CheckinCard currency={currency} onCheckin={onCheckin} />
      )}

      {!showCheckin && (
        <>
        <div
          className={clsx(
            "prose dark:prose-invert min-w-0 print:hidden",
            outlet ? "w-3/5" : "mx-auto w-full max-w-5xl flex-auto",
          )}
        >
          <Chat />
        </div>

        {outlet && (
          <aside className="fixed top-0 right-14 z-20 w-[calc(40%-3.5rem)] h-screen flex flex-col overflow-y-auto border-l border-zinc-200 dark:border-zinc-700 print:static print:w-full print:h-auto print:overflow-visible print:border-none">
            <Outlet />
          </aside>
        )}

        <RightRail />
        </>
      )}
    </article>
  );
}
