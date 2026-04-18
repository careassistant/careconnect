import { Link } from "react-router-dom";
import { useState } from "react";
import clsx from "clsx";

import { Header } from "@/layouts/Header";
import { Logo } from "@/layouts/Logo";
import { AppNavigation } from "@/layouts/AppNavigation";

export function ChatLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  const [collapsed, setCollapsed] = useState(false);

  return (
    <div className={clsx("h-full transition-[margin] duration-200", collapsed ? "lg:ml-[calc(4rem+1px)]" : "lg:ml-[calc(18rem+1px)] xl:ml-[calc(20rem+1px)]")}>
      <header className="contents lg:pointer-events-none lg:fixed lg:inset-0 lg:z-40 lg:flex print:hidden">
        <div className={clsx(
          "contents lg:pointer-events-auto lg:flex lg:flex-col lg:overflow-y-auto lg:pt-4 lg:pb-8 lg:dark:border-white/10 transition-[width,padding] duration-200",
          collapsed ? "lg:w-16 lg:px-3" : "lg:w-72 xl:w-80 lg:px-6",
        )}>
          <div className={clsx("hidden lg:flex", collapsed && "justify-center")}>
            <Link to="/" aria-label="Home">
              <Logo collapsed={collapsed} className="h-6" />
            </Link>
          </div>
          <AppNavigation collapsed={collapsed} onToggle={() => setCollapsed((prev) => !prev)} className="hidden lg:mt-10 lg:block lg:flex-1" />
        </div>
        <button
          onClick={() => setCollapsed((prev) => !prev)}
          className="hidden lg:block lg:pointer-events-auto w-px cursor-col-resize bg-zinc-900/10 transition-colors hover:w-1 hover:bg-emerald-500 dark:bg-white/10 dark:hover:bg-emerald-500"
          title={collapsed ? "Expand sidebar" : "Collapse sidebar"}
          aria-label={collapsed ? "Expand sidebar" : "Collapse sidebar"}
        />
      </header>
      <div className="relative flex h-full flex-col px-4 pt-14 sm:px-6 lg:px-8">
        <Header className="print:hidden" collapsed={collapsed} />
        <main className="flex-auto">{children}</main>
      </div>
    </div>
  );
}
