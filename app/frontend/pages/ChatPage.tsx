import { useParams } from "react-router-dom";
import { HeroPattern } from "@/components/HeroPattern";
import { Chat } from "@/features/Chat";
import { CareAppProvider } from "@/features/Chat/CareAppContext";
import { OrderCheckoutPanel } from "@/features/Chat/OrderCheckoutPanel";

function ChatPageContent() {
  const { orderIds } = useParams();
  const checkoutOpen = !!orderIds;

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

          {checkoutOpen && (
            <div className="w-[360px] flex-shrink-0 p-4 sticky top-16 self-start max-h-[calc(100vh-5rem)] flex flex-col">
              <OrderCheckoutPanel />
            </div>
          )}
        </div>
      </article>
    </>
  );
}

export function ChatPage() {
  return (
    <CareAppProvider>
      <ChatPageContent />
    </CareAppProvider>
  );
}
