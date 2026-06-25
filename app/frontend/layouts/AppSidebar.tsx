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
import clsx from 'clsx';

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
import { useCurrentUser, useSwitchOrganization } from "@/features/Catalog/useCatalog";

function csrfToken(): string {
  const meta = document.querySelector<HTMLMetaElement>(
    'meta[name="csrf-token"]',
  );
  return meta?.content ?? "";
}

async function signOut(): Promise<void> {
  await fetch("/account/sign_out", {
    method: "DELETE",
    headers: { "X-CSRF-Token": csrfToken(), Accept: "application/json" },
    credentials: "same-origin",
  }).catch(() => {});
  window.location.assign("/account/sign_in");
}

type NavItem = {
  title: string;
  href: string;
  icon: React.ComponentType<{ className?: string; "data-slot"?: string }>;
};

const NAV_ITEMS: NavItem[] = [
  { title: "Assistant", href: "/", icon: ChatBubbleLeftRightIcon },
  { title: "Dashboard", href: "/dashboards", icon: ChartBarSquareIcon },
  { title: "Customers", href: "/customers", icon: UsersIcon },
  { title: "Providers", href: "/providers/page", icon: UserCircleIcon },
  { title: "Catalogs", href: "/catalogs", icon: SwatchIcon },
];

export function CCAvatar({ src = null, square = false, initials, alt = '', className, ...props }) {
  return (
    <span
      data-slot="avatar"
      {...props}
      className={clsx(
        className,
        // Basic layout
        'inline-grid shrink-0 align-middle [--avatar-radius:20%] *:col-start-1 *:row-start-1',
        'outline -outline-offset-1 outline-black/10 dark:outline-white/10',
        // Border radius
        square ? 'rounded-(--avatar-radius) *:rounded-(--avatar-radius)' : 'rounded-full *:rounded-full'
      )}
    >
      <svg fill="currentColor" viewBox="0 0 168 22" className="h-6 text-zinc-950 dark:text-white forced-colors:text-[CanvasText]">
        <path fillRule="evenodd" clipRule="evenodd" d="M6.99906 0.5L6.57031 0.742752L0.570312 10.7428V11.2572L6.57031 21.2572L6.99906 21.5H18.9991L19.3526 20.6464L16.8526 18.1464L16.4991 18H9.27424L4.8409 11L9.27424 4H16.4991L16.8526 3.85355L19.3526 1.35355L18.9991 0.5H6.99906Z" />
        <path fillRule="evenodd" clipRule="evenodd" d="M9.24 6.59 L9.06 6.69 L6.54 10.89 V11.11 L9.06 15.31 L9.24 15.41 H14.28 L14.43 15.05 L11.93 12.55 L11.77 11.91 H11.51 L10.81 11 L11.51 10.09 H11.77 L11.93 9.45 L14.43 6.95 L14.28 6.59 H9.24 Z" />
      </svg>
    </span>
  )
}

function isActive(pathname: string, href: string): boolean {
  if (href === "/") return pathname === "/";
  return pathname === href || pathname.startsWith(href + "/");
}

function WorkspaceDropdown({ collapsed }: { collapsed: boolean }) {
  const { data: me } = useCurrentUser();
  const switchOrg = useSwitchOrganization();
  const orgs = me?.organizations ?? [];
  const currentOrg = orgs.find((o) => o.current);

  return (
    <Dropdown>
      <DropdownButton as={SidebarItem} className="lg:mb-2">
        <CCAvatar initials="CC" square />
        {!collapsed && (
          <>
            <SidebarLabel>{currentOrg?.organization ?? "Care Connect"}</SidebarLabel>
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
        {orgs.length > 1 && (
          <>
            <DropdownDivider />
            <DropdownItem disabled>
              <DropdownLabel>Switch organization</DropdownLabel>
            </DropdownItem>
            {orgs.map((org) => (
              <DropdownItem
                key={org.id}
                onClick={() => !org.current && switchOrg.mutate(org.id)}
                disabled={org.current || switchOrg.isPending}
              >
                <DropdownLabel>
                  {org.organization}
                  {org.current ? " ✓" : ""}
                </DropdownLabel>
              </DropdownItem>
            ))}
          </>
        )}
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
