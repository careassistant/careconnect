import { NavLink } from "react-router-dom";

export function RailIcon({ to, label, badge = 0, icon }) {
  const displayBadge = badge > 99 ? "99+" : String(badge);
  const ariaLabel = badge > 0 ? `${label}, ${badge}` : label;

  return (
    <NavLink
      to={to}
      end
      aria-label={ariaLabel}
      title={label}
      className={({ isActive }) =>
        `relative flex h-16 items-center justify-center transition outline-none focus:outline-none focus-visible:outline-none ring-0 focus:ring-0 focus-visible:ring-0 ${
          isActive ? "cc-rail-cell--active" : "cc-rail-cell"
        }`
      }
    >
      {({ isActive }) => (
        <>
          {isActive && (
            <span
              aria-hidden="true"
              className="absolute left-0 top-3 bottom-3 w-[3px] rounded-r-full"
              style={{ background: "var(--cc-rail-icon-active)" }}
            />
          )}
          <span
            className="flex size-6 items-center justify-center"
            style={{
              color: isActive
                ? "var(--cc-rail-icon-active)"
                : badge > 0
                  ? "var(--cc-rail-icon)"
                  : "var(--cc-rail-icon-muted)",
            }}
          >
            {icon}
          </span>
          {badge > 0 && (
            <span
              className="absolute top-2 right-2 flex h-5 min-w-5 items-center justify-center rounded-full px-1 text-[10px] font-bold leading-none"
              style={{
                background: "var(--cc-badge-bg)",
                color: "var(--cc-badge-text)",
              }}
            >
              {displayBadge}
            </span>
          )}
        </>
      )}
    </NavLink>
  );
}
