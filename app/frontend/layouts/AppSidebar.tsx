import {
  ArrowLeftEndOnRectangleIcon,
  ArrowRightEndOnRectangleIcon,
  ChartBarSquareIcon,
  ChatBubbleLeftRightIcon,
  Cog6ToothIcon,
  MoonIcon,
  SunIcon,
  SwatchIcon,
  UserCircleIcon,
  UsersIcon,
} from "@heroicons/react/20/solid";
import { useTheme } from "next-themes";
import React from "react";
import { useLocation } from "react-router-dom";

import { Avatar } from "@/components/catalyst/avatar";
import {
  Dropdown,
  DropdownButton,
  DropdownDivider,
  DropdownItem,
  DropdownLabel,
  DropdownMenu,
} from "@/components/catalyst/dropdown";
import {
  Sidebar,
  SidebarBody,
  SidebarFooter,
  SidebarHeader,
  SidebarHeading,
  SidebarItem,
  SidebarLabel,
  SidebarSection,
  SidebarSpacer,
} from "@/components/catalyst/sidebar";
import { useSidebarCollapse } from "@/layouts/AppSidebarLayout";

function csrfToken(): string {
  const meta = document.querySelector<HTMLMetaElement>(
    'meta[name="csrf-token"]',
  );
  return meta?.content ?? "";
}

async function signOut(): Promise<void> {
  await fetch("/accounts/sign_out", {
    method: "DELETE",
    headers: { "X-CSRF-Token": csrfToken(), Accept: "application/json" },
    credentials: "same-origin",
  }).catch(() => {});
  window.location.assign("/accounts/sign_in");
}

type NavItem = {
  title: string;
  href: string;
  icon: React.ComponentType<{ className?: string; "data-slot"?: string }>;
};

const NAV_ITEMS: NavItem[] = [
  { title: "Assistant", href: "/", icon: ChatBubbleLeftRightIcon },
  { title: "Dashboard", href: "/dashboards", icon: ChartBarSquareIcon },
  { title: "Staff", href: "/staff", icon: UserCircleIcon },
  { title: "Customers", href: "/customers", icon: UsersIcon },
  { title: "Catalogs", href: "/catalogs", icon: SwatchIcon },
];

function isActive(pathname: string, href: string): boolean {
  if (href === "/") return pathname === "/";
  return pathname === href || pathname.startsWith(href + "/");
}

function WorkspaceDropdown({ collapsed }: { collapsed: boolean }) {
  return (
    <Dropdown>
      <DropdownButton as={SidebarItem} className="lg:mb-2">
        <Avatar initials="CC" square />
        {!collapsed && (
          <>
            <SidebarLabel>Care Connect</SidebarLabel>
            <svg
              viewBox="0 0 20 20"
              fill="currentColor"
              data-slot="icon"
              aria-hidden="true"
            >
              <path
                d="M5 8l5-5 5 5M5 12l5 5 5-5"
                stroke="currentColor"
                strokeWidth="1.5"
                fill="none"
              />
            </svg>
          </>
        )}
      </DropdownButton>
      <DropdownMenu className="min-w-64" anchor="bottom start">
        <DropdownItem href="#">
          <Cog6ToothIcon />
          <DropdownLabel>Organization settings</DropdownLabel>
        </DropdownItem>
        <DropdownDivider />
        <DropdownItem disabled>
          <DropdownLabel>Switch organization</DropdownLabel>
        </DropdownItem>
      </DropdownMenu>
    </Dropdown>
  );
}

function AccountDropdown({ collapsed }: { collapsed: boolean }) {
  const { setTheme, theme } = useTheme();
  return (
    <Dropdown>
      <DropdownButton as={SidebarItem}>
        <Avatar initials="•" square />
        {!collapsed && (
          <>
            <SidebarLabel>Account</SidebarLabel>
            <svg
              viewBox="0 0 20 20"
              fill="currentColor"
              data-slot="icon"
              aria-hidden="true"
            >
              <path
                d="M5 8l5-5 5 5M5 12l5 5 5-5"
                stroke="currentColor"
                strokeWidth="1.5"
                fill="none"
              />
            </svg>
          </>
        )}
      </DropdownButton>
      <DropdownMenu className="min-w-56" anchor="top start">
        <DropdownItem href="#">
          <UserCircleIcon />
          <DropdownLabel>My profile</DropdownLabel>
        </DropdownItem>
        <DropdownItem href="#">
          <Cog6ToothIcon />
          <DropdownLabel>Settings</DropdownLabel>
        </DropdownItem>
        {/* <DropdownDivider /> */}
        {/* <SidebarHeading>Theme</SidebarHeading> */}
        {/* <DropdownItem onClick={() => setTheme("light")}> */}
        {/*   <SunIcon /> */}
        {/*   <DropdownLabel>Light{theme === "light" ? " ✓" : ""}</DropdownLabel> */}
        {/* </DropdownItem> */}
        {/* <DropdownItem onClick={() => setTheme("dark")}> */}
        {/*   <MoonIcon /> */}
        {/*   <DropdownLabel>Dark{theme === "dark" ? " ✓" : ""}</DropdownLabel> */}
        {/* </DropdownItem> */}
        {/* <DropdownItem onClick={() => setTheme("system")}> */}
        {/*   <DropdownLabel>System{theme === "system" ? " ✓" : ""}</DropdownLabel> */}
        {/* </DropdownItem> */}
        <DropdownDivider />
        <DropdownItem onClick={signOut}>
          <DropdownLabel>Sign out</DropdownLabel>
        </DropdownItem>
      </DropdownMenu>
    </Dropdown>
  );
}

function CollapseToggle({
  collapsed,
  onClick,
}: {
  collapsed: boolean;
  onClick: () => void;
}) {
  const Icon = collapsed
    ? ArrowRightEndOnRectangleIcon
    : ArrowLeftEndOnRectangleIcon;
  return (
    <div className="mt-1 flex justify-end">
      <button
        type="button"
        onClick={onClick}
        title={collapsed ? "Expand sidebar" : "Collapse sidebar"}
        aria-label={collapsed ? "Expand sidebar" : "Collapse sidebar"}
        className="rounded-lg p-2 text-zinc-400 transition hover:bg-zinc-100 hover:text-zinc-900 dark:hover:bg-white/5 dark:hover:text-white"
      >
        <Icon className="size-5" />
      </button>
    </div>
  );
}

export function AppSidebar() {
  const { collapsed, toggle } = useSidebarCollapse();
  const { pathname } = useLocation();

  return (
    <Sidebar>
      <SidebarHeader>
        <WorkspaceDropdown collapsed={collapsed} />
      </SidebarHeader>

      <SidebarBody>
        <SidebarSection>
          {NAV_ITEMS.map(({ href, title, icon: Icon }) => (
            <SidebarItem
              key={href}
              href={href}
              current={isActive(pathname, href)}
              title={collapsed ? title : undefined}
              aria-label={collapsed ? title : undefined}
            >
              <Icon />
              {!collapsed && <SidebarLabel>{title}</SidebarLabel>}
            </SidebarItem>
          ))}
        </SidebarSection>
        <SidebarSpacer />
        <SidebarSection>
          <CollapseToggle collapsed={collapsed} onClick={toggle} />
        </SidebarSection>
      </SidebarBody>

      <SidebarFooter>
        <AccountDropdown collapsed={collapsed} />
      </SidebarFooter>
    </Sidebar>
  );
}
