// Ambient type shim for vendored Catalyst .jsx files. See README.md.
// Keeps the .jsx files byte-for-byte upstream while letting .tsx consumers
// import them with loose types. Expand per-export if stricter typing is ever
// needed; add new module blocks as additional Catalyst modules are consumed
// by .tsx code.

declare module "@/components/catalyst/sidebar" {
  import type { FC, PropsWithChildren, HTMLAttributes } from "react";
  type AnyProps = PropsWithChildren<HTMLAttributes<HTMLElement>> &
    Record<string, unknown>;
  export const Sidebar: FC<AnyProps>;
  export const SidebarHeader: FC<AnyProps>;
  export const SidebarBody: FC<AnyProps>;
  export const SidebarFooter: FC<AnyProps>;
  export const SidebarSection: FC<AnyProps>;
  export const SidebarDivider: FC<AnyProps>;
  export const SidebarSpacer: FC<AnyProps>;
  export const SidebarHeading: FC<AnyProps>;
  export const SidebarItem: FC<AnyProps & { current?: boolean; href?: string }>;
  export const SidebarLabel: FC<AnyProps>;
}

declare module "@/components/catalyst/navbar" {
  import type { FC, PropsWithChildren, HTMLAttributes } from "react";
  type AnyProps = PropsWithChildren<HTMLAttributes<HTMLElement>> &
    Record<string, unknown>;
  export const Navbar: FC<AnyProps>;
  export const NavbarDivider: FC<AnyProps>;
  export const NavbarSection: FC<AnyProps>;
  export const NavbarSpacer: FC<AnyProps>;
  export const NavbarItem: FC<AnyProps & { href?: string; current?: boolean }>;
  export const NavbarLabel: FC<AnyProps>;
}

declare module "@/components/catalyst/dropdown" {
  import type { FC, PropsWithChildren, HTMLAttributes, ElementType } from "react";
  type AnyProps = PropsWithChildren<HTMLAttributes<HTMLElement>> &
    Record<string, unknown>;
  export const Dropdown: FC<AnyProps>;
  export const DropdownButton: FC<AnyProps & { as?: ElementType }>;
  export const DropdownMenu: FC<AnyProps & { anchor?: string }>;
  export const DropdownItem: FC<
    AnyProps & { href?: string; disabled?: boolean; onClick?: () => void }
  >;
  export const DropdownHeader: FC<AnyProps>;
  export const DropdownSection: FC<AnyProps>;
  export const DropdownHeading: FC<AnyProps>;
  export const DropdownDivider: FC<AnyProps>;
  export const DropdownLabel: FC<AnyProps>;
  export const DropdownDescription: FC<AnyProps>;
  export const DropdownShortcut: FC<AnyProps>;
}

declare module "@/components/catalyst/avatar" {
  import type { FC, HTMLAttributes } from "react";
  type AnyProps = HTMLAttributes<HTMLElement> & Record<string, unknown>;
  export const Avatar: FC<
    AnyProps & { src?: string | null; initials?: string; square?: boolean; alt?: string }
  >;
  export const AvatarButton: FC<AnyProps & { src?: string | null; initials?: string }>;
}
