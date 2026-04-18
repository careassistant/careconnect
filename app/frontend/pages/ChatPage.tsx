import { Outlet, useOutlet } from "react-router-dom";
import { HeroPattern } from "@/components/HeroPattern";
import { Chat } from "@/features/Chat";
import { CareAppProvider } from "@/features/Chat/CareAppContext";

function ChatPageContent() {
  const outlet = useOutlet();

  return (
    <>
      <HeroPattern />

      <article className="flex h-full flex-col pt-16">
        <div className="flex flex-auto min-h-0">
          <div className="prose dark:prose-invert flex-auto min-w-0 print:hidden">
            <div className="[html_:where(&>*)]:mx-auto [html_:where(&>*)]:max-w-2xl lg:[html_:where(&>*)]:mx-[calc(50%-min(50%,var(--container-lg)))] lg:[html_:where(&>*)]:max-w-3xl">
              <Chat />
            </div>
          </div>

          {outlet && (
            <div className="w-[360px] flex-shrink-0 p-4 sticky top-16 self-start h-[calc(90vh-5rem)] flex flex-col">
              <Outlet />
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
