import { useParams, useNavigate, useSearchParams } from "react-router-dom"
import { PaymentStep } from "@/features/Chat/OrderCheckoutPanel/PaymentStep"

export function OrderPaymentPanel() {
  const { orderIds } = useParams()
  const navigate = useNavigate()
  const [searchParams] = useSearchParams()

  const totalCents   = parseInt(searchParams.get("total") ?? "0", 10)
  const currencyIso  = searchParams.get("currency") ?? "PHP"
  const isMultiOrder = searchParams.get("multi") === "1"
  const autoRecipient = searchParams.get("recipient") ?? null

  function handleConfirm(_result) {
    // TODO: POST /orders/pay with result.method, result.tenderedCents, result.changeCents
    // On success, navigate to the invoice:
    // navigate(`/invoice/${responseInvoiceId}`)
  }

  return (
    <PaymentStep
      totalCents={totalCents}
      currencyIso={currencyIso}
      isMultiOrder={isMultiOrder}
      autoRecipient={autoRecipient}
      onBack={() => navigate(`/checkout/${orderIds}`)}
      onConfirm={handleConfirm}
    />
  )
}
