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

declare module "@/components/catalyst/heading" {
  import type { FC, PropsWithChildren, HTMLAttributes } from "react";
  type AnyProps = PropsWithChildren<HTMLAttributes<HTMLElement>> &
    Record<string, unknown>;
  export const Heading: FC<AnyProps & { level?: 1 | 2 | 3 | 4 | 5 | 6 }>;
  export const Subheading: FC<AnyProps & { level?: 1 | 2 | 3 | 4 | 5 | 6 }>;
}

declare module "@/components/catalyst/text" {
  import type { FC, PropsWithChildren, HTMLAttributes } from "react";
  type AnyProps = PropsWithChildren<HTMLAttributes<HTMLElement>> &
    Record<string, unknown>;
  export const Text: FC<AnyProps>;
  export const TextLink: FC<AnyProps & { href?: string }>;
  export const Strong: FC<AnyProps>;
  export const Code: FC<AnyProps>;
}

declare module "@/components/catalyst/button" {
  import type { FC, PropsWithChildren, ButtonHTMLAttributes, ElementType, Ref } from "react";
  type AnyProps = PropsWithChildren<ButtonHTMLAttributes<HTMLButtonElement>> &
    Record<string, unknown>;
  export const Button: FC<
    AnyProps & {
      color?: string;
      outline?: boolean;
      plain?: boolean;
      href?: string;
      as?: ElementType;
      ref?: Ref<HTMLButtonElement>;
    }
  >;
  export const TouchTarget: FC<PropsWithChildren>;
}

declare module "@/components/catalyst/link" {
  import type { FC, PropsWithChildren, AnchorHTMLAttributes } from "react";
  type AnyProps = PropsWithChildren<AnchorHTMLAttributes<HTMLAnchorElement>> &
    Record<string, unknown>;
  export const Link: FC<AnyProps & { href?: string; to?: string }>;
}

declare module "@/components/catalyst/badge" {
  import type { FC, PropsWithChildren, HTMLAttributes } from "react";
  type AnyProps = PropsWithChildren<HTMLAttributes<HTMLElement>> &
    Record<string, unknown>;
  export const Badge: FC<AnyProps & { color?: string }>;
}

declare module "@/components/catalyst/table" {
  import type { FC, PropsWithChildren, HTMLAttributes, TdHTMLAttributes, ThHTMLAttributes } from "react";
  type AnyProps = PropsWithChildren<HTMLAttributes<HTMLElement>> &
    Record<string, unknown>;
  export const Table: FC<AnyProps & { bleed?: boolean; dense?: boolean; grid?: boolean; striped?: boolean }>;
  export const TableHead: FC<AnyProps>;
  export const TableBody: FC<AnyProps>;
  export const TableRow: FC<AnyProps & { href?: string }>;
  export const TableHeader: FC<PropsWithChildren<ThHTMLAttributes<HTMLTableCellElement>> & Record<string, unknown>>;
  export const TableCell: FC<PropsWithChildren<TdHTMLAttributes<HTMLTableCellElement>> & Record<string, unknown>>;
}

declare module "@/components/catalyst/input" {
  import type { FC, InputHTMLAttributes, Ref } from "react";
  type AnyProps = InputHTMLAttributes<HTMLInputElement> & Record<string, unknown>;
  export const Input: FC<AnyProps & { ref?: Ref<HTMLInputElement> }>;
}

declare module "@/components/catalyst/select" {
  import type { FC, SelectHTMLAttributes, Ref } from "react";
  type AnyProps = SelectHTMLAttributes<HTMLSelectElement> & Record<string, unknown>;
  export const Select: FC<AnyProps & { ref?: Ref<HTMLSelectElement> }>;
}

declare module "@/components/catalyst/fieldset" {
  import type { FC, PropsWithChildren, HTMLAttributes } from "react";
  type AnyProps = PropsWithChildren<HTMLAttributes<HTMLElement>> &
    Record<string, unknown>;
  export const Fieldset: FC<AnyProps>;
  export const Legend: FC<AnyProps>;
  export const FieldGroup: FC<AnyProps>;
  export const Field: FC<AnyProps>;
  export const Label: FC<AnyProps>;
  export const Description: FC<AnyProps>;
  export const ErrorMessage: FC<AnyProps>;
}
