import clsx from "clsx";
import { Outlet, useOutlet } from "react-router-dom";
import { Chat } from "@/features/Chat";
import { RightRail } from "@/features/Chat/RightRail";

export function ChatPage() {
  const outlet = useOutlet();

  return (
    <article className="flex flex-col pr-14">
      <div
        className={clsx(
          "prose dark:prose-invert min-w-0 print:hidden",
          outlet ? "w-1/2" : "mx-auto w-full max-w-5xl flex-auto",
        )}
      >
        <Chat />
      </div>

      {outlet && (
        <aside className="fixed top-0 right-14 w-[calc(50%-3.5rem)] h-screen flex flex-col overflow-y-auto border-l border-zinc-200 dark:border-zinc-700">
          <Outlet />
        </aside>
      )}

      <RightRail />
    </article>
  );
}
