import { PaymentStep as BasePaymentStep } from "../OrderPaymentPanel/PaymentStep";

export function PaymentStep({
  totalCents,
  currencyIso,
  isSubmitting = false,
  error = null,
  onBack,
  onConfirm,
}) {
  function handleConfirm({ method, tenderedCents, changeCents }) {
    onConfirm({ method, tenderedCents, changeCents });
  }

  return (
    <BasePaymentStep
      totalCents={totalCents}
      currencyIso={currencyIso}
      isSubmitting={isSubmitting}
      error={error}
      onBack={onBack}
      onConfirm={handleConfirm}
    />
  );
}
