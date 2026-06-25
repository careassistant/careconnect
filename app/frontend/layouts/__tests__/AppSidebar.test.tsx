import { render, screen, fireEvent } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { AppSidebar } from "../AppSidebar";

jest.mock("next-themes", () => ({
  useTheme: () => ({ theme: "light", setTheme: jest.fn() }),
}));

jest.mock("@/layouts/AppSidebarLayout", () => ({
  useSidebarCollapse: () => ({ collapsed: false, toggle: jest.fn() }),
}));

jest.mock("@/features/Catalog/useCatalog", () => ({
  useCurrentUser: jest.fn(),
  useSwitchOrganization: jest.fn(),
}));

jest.mock("@/components/catalyst/avatar", () => ({
  Avatar: ({ initials }: { initials: string }) => <span>{initials}</span>,
}));

jest.mock("@/components/catalyst/sidebar", () => ({
  Sidebar: ({ children }: { children: React.ReactNode }) => <div data-testid="sidebar">{children}</div>,
  SidebarHeader: ({ children }: { children: React.ReactNode }) => <div>{children}</div>,
  SidebarBody: ({ children }: { children: React.ReactNode }) => <div>{children}</div>,
  SidebarFooter: ({ children }: { children: React.ReactNode }) => <div>{children}</div>,
  SidebarItem: ({ children, href, onClick, ...rest }: any) =>
    href ? <a href={href} {...rest}>{children}</a> : <button onClick={onClick} {...rest}>{children}</button>,
  SidebarLabel: ({ children }: { children: React.ReactNode }) => <span>{children}</span>,
  SidebarSection: ({ children }: { children: React.ReactNode }) => <div>{children}</div>,
  SidebarSpacer: () => <div />,
  SidebarHeading: ({ children }: { children: React.ReactNode }) => <div>{children}</div>,
}));

jest.mock("@/components/catalyst/dropdown", () => ({
  Dropdown: ({ children }: { children: React.ReactNode }) => <div>{children}</div>,
  DropdownButton: ({ children }: { children: React.ReactNode }) => <button>{children}</button>,
  DropdownMenu: ({ children }: { children: React.ReactNode }) => <div>{children}</div>,
  DropdownItem: ({ children, onClick, disabled }: any) => (
    <button onClick={onClick} disabled={disabled}>{children}</button>
  ),
  DropdownLabel: ({ children }: { children: React.ReactNode }) => <span>{children}</span>,
  DropdownDivider: () => <hr />,
}));

const { useCurrentUser, useSwitchOrganization } = require("@/features/Catalog/useCatalog");

const ORG_ACME = { id: "AO111", roles: ["owner"], current: true, organization: "Acme Clinic" };
const ORG_BETA = { id: "AO222", roles: ["user"], current: false, organization: "Beta Studio" };

function renderSidebar() {
  return render(
    <MemoryRouter>
      <AppSidebar />
    </MemoryRouter>,
  );
}

describe("AppSidebar", () => {
  beforeEach(() => {
    jest.clearAllMocks();
    useSwitchOrganization.mockReturnValue({ mutate: jest.fn(), isPending: false });
  });

  describe("WorkspaceDropdown — org name label", () => {
    it("shows the current organization name when loaded", () => {
      useCurrentUser.mockReturnValue({ data: { organizations: [ORG_ACME] } });
      renderSidebar();
      expect(screen.getByText("Acme Clinic")).toBeInTheDocument();
    });

    it("falls back to 'Care Connect' while data is loading", () => {
      useCurrentUser.mockReturnValue({ data: undefined });
      renderSidebar();
      expect(screen.getByText("Care Connect")).toBeInTheDocument();
    });

    it("falls back to 'Care Connect' when organizations is empty", () => {
      useCurrentUser.mockReturnValue({ data: { organizations: [] } });
      renderSidebar();
      expect(screen.getByText("Care Connect")).toBeInTheDocument();
    });
  });

  describe("WorkspaceDropdown — single organization", () => {
    beforeEach(() => {
      useCurrentUser.mockReturnValue({ data: { organizations: [ORG_ACME] } });
    });

    it("does not render any org switcher items", () => {
      renderSidebar();
      expect(screen.queryByText("Beta Studio")).not.toBeInTheDocument();
    });

    it("does not render any org name as a clickable list item", () => {
      renderSidebar();
      const buttons = screen.getAllByRole("button");
      const orgItems = buttons.filter((b) => b.textContent === "Acme Clinic ✓");
      expect(orgItems).toHaveLength(0);
    });
  });

  describe("WorkspaceDropdown — multiple organizations", () => {
    const mutate = jest.fn();

    beforeEach(() => {
      useCurrentUser.mockReturnValue({ data: { organizations: [ORG_ACME, ORG_BETA] } });
      useSwitchOrganization.mockReturnValue({ mutate, isPending: false });
    });

    it("renders all organization names", () => {
      renderSidebar();
      expect(screen.getByText("Acme Clinic")).toBeInTheDocument();
      expect(screen.getByText(/Beta Studio/)).toBeInTheDocument();
    });

    it("marks the current org with ✓", () => {
      renderSidebar();
      expect(screen.getByText(/Acme Clinic ✓/)).toBeInTheDocument();
    });

    it("does not mark the non-current org with ✓", () => {
      renderSidebar();
      expect(screen.queryByText(/Beta Studio ✓/)).not.toBeInTheDocument();
    });

    it("disables the current org's item", () => {
      renderSidebar();
      const buttons = screen.getAllByRole("button");
      const acmeButton = buttons.find((b) => b.textContent?.includes("Acme Clinic ✓"));
      expect(acmeButton).toBeDisabled();
    });

    it("calls mutate with the org id when a non-current org is clicked", () => {
      renderSidebar();
      const buttons = screen.getAllByRole("button");
      const betaButton = buttons.find((b) => b.textContent?.includes("Beta Studio"));
      fireEvent.click(betaButton!);
      expect(mutate).toHaveBeenCalledWith("AO222");
    });

    it("does not call mutate when the current org is clicked", () => {
      renderSidebar();
      const buttons = screen.getAllByRole("button");
      const acmeButton = buttons.find((b) => b.textContent?.includes("Acme Clinic ✓"));
      fireEvent.click(acmeButton!);
      expect(mutate).not.toHaveBeenCalled();
    });

    it("disables the non-current org item while a switch is pending", () => {
      useSwitchOrganization.mockReturnValue({ mutate, isPending: true });
      renderSidebar();
      const buttons = screen.getAllByRole("button");
      const betaItem = buttons.find((b) => b.textContent === "Beta Studio");
      expect(betaItem).toBeDisabled();
    });
  });

  describe("navigation items", () => {
    beforeEach(() => {
      useCurrentUser.mockReturnValue({ data: { organizations: [ORG_ACME] } });
    });

    it("renders all nav item labels", () => {
      renderSidebar();
      expect(screen.getByText("Assistant")).toBeInTheDocument();
      expect(screen.getByText("Dashboard")).toBeInTheDocument();
      expect(screen.getByText("Customers")).toBeInTheDocument();
      expect(screen.getByText("Providers")).toBeInTheDocument();
      expect(screen.getByText("Catalogs")).toBeInTheDocument();
    });
  });
});
