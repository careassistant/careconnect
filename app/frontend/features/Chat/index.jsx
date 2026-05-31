import { ChatBox } from "./Box";
import { Conversation } from "./Conversation";
import { AutocompleteProvider } from "./AutocompleteContext";
import { useCareApp } from "./CareAppContext";
import { CheckinModal } from "./Cashier/CheckinModal";
import { CheckoutModal } from "./Cashier/CheckoutModal";
import { CashierBar } from "./Cashier/CashierBar";
import { useCallback, useEffect, useRef, useState } from "react";

export function Chat() {
  const conversationRef = useRef(null);
  const [thinking, setThinking] = useState(false);
  const [sending, setSending] = useState(null);
  const [checkingOut, setCheckingOut] = useState(false);
  const { perform, addBroadcastListener, cashier, currency } = useCareApp();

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

      <CheckinModal open={!cashier} currency={currency} onCheckin={onCheckin} />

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
