import { useParams, useNavigate, useSearchParams } from "react-router-dom"
import { HeroPattern } from "@/components/HeroPattern"
import { Chat } from "@/features/Chat"
import { CareAppProvider } from "@/features/Chat/CareAppContext"
import { PaymentStep } from "@/features/Chat/OrderCheckoutPanel/PaymentStep"

function PaymentPageContent() {
  const { orderIds } = useParams()
  const navigate = useNavigate()
  const [searchParams] = useSearchParams()

  const totalCents = parseInt(searchParams.get("total") ?? "0", 10)
  const currencyIso = searchParams.get("currency") ?? "PHP"

  function handleConfirm(_result) {
    // TODO: POST /orders/pay with result.method, result.tenderedCents, result.changeCents
  }

  return (
    <>
      <HeroPattern />

      <article className="flex h-full flex-col pt-16">
        <div className="flex flex-auto min-h-0">
          <div className="prose dark:prose-invert flex-auto min-w-0">
            <div className="[html_:where(&>*)]:mx-auto [html_:where(&>*)]:max-w-2xl lg:[html_:where(&>*)]:mx-[calc(50%-min(50%,var(--container-lg)))] lg:[html_:where(&>*)]:max-w-3xl">
              <Chat />
            </div>
          </div>

          <div className="w-[360px] flex-shrink-0 p-4 sticky top-16 self-start h-[calc(90vh-5rem)] flex flex-col">
            <PaymentStep
              totalCents={totalCents}
              currencyIso={currencyIso}
              onBack={() => navigate(`/checkout/${orderIds}`)}
              onConfirm={handleConfirm}
            />
          </div>
        </div>
      </article>
    </>
  )
}

export function PaymentPage() {
  return (
    <CareAppProvider>
      <PaymentPageContent />
    </CareAppProvider>
  )
}
