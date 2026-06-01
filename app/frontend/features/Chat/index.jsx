import { ChatBox } from "./Box";
import { Conversation } from "./Conversation";
import { AutocompleteProvider } from "./AutocompleteContext";
import { useCareApp } from "./CareAppContext";
import { CheckoutModal } from "./Cashier/CheckoutModal";
import { CashierBar } from "./Cashier/CashierBar";
import { Dialog, DialogBody, DialogTitle } from "@/components/catalyst/dialog";
import { useCallback, useEffect, useRef, useState } from "react";
import clsx from "clsx";

export function Chat({ outlet }) {
  const conversationRef = useRef(null);
  const [thinking, setThinking] = useState(false);
  const [sending, setSending] = useState(null);
  const [checkingOut, setCheckingOut] = useState(false);
  const { perform, addBroadcastListener, cashier, cableConnected, account } = useCareApp();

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

  const onCheckout = useCallback(
    (closing_cash_cents) => {
      perform("checkout", { closing_cash_cents });
      setCheckingOut(false);
    },
    [perform],
  );

  return (
    <div
      className={clsx(
        "prose dark:prose-invert min-w-0 print:hidden",
        outlet ? "w-3/5" : "mx-auto w-full max-w-5xl flex-auto",
      )}
    >
      {cashier && (
        <CashierBar
          cashier={cashier}
          onCheckOut={() => setCheckingOut(true)}
        />
      )}
      <AutocompleteProvider>
        <div className="flex flex-col justify-center min-h-[800px]">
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
    </div>
  );
}
