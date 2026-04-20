import clsx from "clsx";
import { Outlet, useOutlet } from "react-router-dom";
import { Chat } from "@/features/Chat";
import { RightRail } from "@/features/Chat/RightRail";
import { useSidebarCollapse } from "@/layouts/AppSidebarLayout";

export function ChatPage() {
  const outlet = useOutlet();
  const { collapsed } = useSidebarCollapse();

  return (
    <article className="flex flex-col">
      <div className="flex">
        <div className="prose dark:prose-invert mx-auto w-full max-w-5xl flex-auto min-w-0 print:hidden">
          <Chat />
        </div>

        {outlet && (
          <aside
            className={clsx(
              "flex flex-col",
              "xl:w-[360px] xl:flex-shrink-0 xl:sticky xl:top-0 xl:self-start xl:h-screen",
              "max-xl:fixed max-xl:inset-y-0 max-xl:right-14 max-xl:z-20",
              "max-lg:left-0",
              collapsed ? "lg:max-xl:left-16" : "lg:max-xl:left-64",
            )}
            style={{ background: "var(--cc-panel-bg)" }}
          >
            <Outlet />
          </aside>
        )}

        <RightRail />
      </div>
    </article>
  );
}
