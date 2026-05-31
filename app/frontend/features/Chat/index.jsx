import { ChatBox } from "./Box";
import { Conversation } from "./Conversation";
import { AutocompleteProvider } from "./AutocompleteContext";
import { useCareApp } from "./CareAppContext";
import { CheckinModal } from "./Cashier/CheckinModal";
import { CheckoutModal } from "./Cashier/CheckoutModal";
import { CashierBar } from "./Cashier/CashierBar";
import { Dialog, DialogBody, DialogTitle } from "@/components/catalyst/dialog";
import { useCallback, useEffect, useRef, useState } from "react";

export function Chat() {
  const conversationRef = useRef(null);
  const [thinking, setThinking] = useState(false);
  const [sending, setSending] = useState(null);
  const [checkingOut, setCheckingOut] = useState(false);
  const { perform, addBroadcastListener, cashier, currency, cableConnected, account } = useCareApp();

  useEffect(() => {
    return addBroadcastListener((data) => {
      if ("thinking" in data) setThinking(!!data.thinking);

      if ("reply" in data) {
        if (data.reply.role === "user") setSending(null);
        conversationRef.current?.addMessage(data.reply);
      }
    });
  }, [addBroadcastListener]);

  const onSubmit = useCallback(
    (text) => {
      setSending(text);
      requestAnimationFrame(() => {
        perform("ask", { message: text });
      });
    },
    [perform],
  );

  const onCheckin = useCallback(
    (opening_cash_cents) => perform("checkin", { opening_cash_cents }),
    [perform],
  );

  const onCheckout = useCallback(
    (closing_cash_cents) => {
      perform("checkout", { closing_cash_cents });
      setCheckingOut(false);
    },
    [perform],
  );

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

  if (account && !cashier) {
    return (
      <CheckinModal
        open={!cashier}
        currency={currency}
        onCheckin={onCheckin} />
    );
  }

  return (
    <AutocompleteProvider>
      <div className="flex flex-col justify-center min-h-[800px]">
        {cashier && (
          <CashierBar
            cashier={cashier}
            onCheckOut={() => setCheckingOut(true)}
          />
        )}
        <Conversation
          ref={conversationRef}
          thinking={thinking}
          sending={sending}
        />
        <ChatBox className="mt-[40px]" minHeight={100} onSubmit={onSubmit} />
      </div>

      {cashier && checkingOut && (
        <CheckoutModal
          cashier={cashier}
          onCheckout={onCheckout}
          onDismiss={() => setCheckingOut(false)}
        />
      )}
    </AutocompleteProvider>
  );
}
