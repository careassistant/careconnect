import { Outlet, useOutlet } from "react-router-dom";
import { Chat } from "@/features/Chat";
import { CareAppProvider } from "@/features/Chat/CareAppContext";

function ChatPageContent() {
  const outlet = useOutlet();

  return (
    <article className="flex h-full flex-col">
      <div className="flex flex-auto min-h-0">
        <div className="prose dark:prose-invert mx-auto w-full max-w-3xl flex-auto min-w-0 print:hidden">
          <Chat />
        </div>

        {outlet && (
          <aside className="w-[360px] flex-shrink-0 p-4 sticky top-0 self-start h-[calc(100vh-1rem)] flex flex-col">
            <Outlet />
          </aside>
        )}
      </div>
    </article>
  );
}

export function ChatPage() {
  return (
    <CareAppProvider>
      <ChatPageContent />
    </CareAppProvider>
  );
}
