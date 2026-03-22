import { Link, useLocation } from "react-router-dom"
import clsx from "clsx"
import {
  ChatBubbleLeftRightIcon,
  ChartBarSquareIcon,
  UserCircleIcon,
  UsersIcon,
  SwatchIcon,
  ArrowLeftEndOnRectangleIcon,
  ArrowRightEndOnRectangleIcon,
} from "@heroicons/react/24/outline"

const menuItems = [
  { title: "Assistant", href: "/", icon: ChatBubbleLeftRightIcon },
  { title: "Dashboard", href: "/dashboards", icon: ChartBarSquareIcon },
  { title: "Staff", href: "/staff", icon: UserCircleIcon },
  { title: "Customers", href: "/customers", icon: UsersIcon },
  { title: "Catalogs", href: "/catalogs", icon: SwatchIcon },
]

export function AppNavigation({ collapsed = false, onToggle, ...props }: { collapsed?: boolean; onToggle?: () => void } & React.ComponentPropsWithoutRef<"nav">) {
  const { pathname } = useLocation()
  const CollapseIcon = collapsed ? ArrowRightEndOnRectangleIcon : ArrowLeftEndOnRectangleIcon

  return (
    <nav {...props}>
      <div className="flex h-full flex-col">
        <ul role="list" className="space-y-1">
          {menuItems.map((item) => {
            const active = item.href === "/"
              ? pathname === "/"
              : pathname.startsWith(item.href)

            return (
              <li key={item.href}>
                <Link
                  to={item.href}
                  title={collapsed ? item.title : undefined}
                  className={clsx(
                    "flex items-center rounded-lg py-2 text-sm font-medium transition",
                    collapsed ? "justify-center px-2" : "gap-3 px-3",
                    active
                      ? "bg-emerald-500/10 text-emerald-600 dark:text-emerald-400"
                      : "text-zinc-600 hover:bg-zinc-100 hover:text-zinc-900 dark:text-zinc-400 dark:hover:bg-zinc-800 dark:hover:text-white",
                  )}
                >
                  <item.icon className="size-5 shrink-0" />
                  {!collapsed && item.title}
                </Link>
              </li>
            )
          })}
        </ul>
        {onToggle && (
          <div className="mt-auto flex justify-end pt-4">
            <button
              onClick={onToggle}
              title={collapsed ? "Expand sidebar" : "Collapse sidebar"}
              className="rounded-lg p-2 text-zinc-400 transition hover:bg-zinc-100 hover:text-zinc-900 dark:hover:bg-zinc-800 dark:hover:text-white"
            >
              <CollapseIcon className="size-5" />
            </button>
          </div>
        )}
      </div>
    </nav>
  )
}
