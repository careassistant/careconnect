export function Logo({
  collapsed = false,
  ...props
}: { collapsed?: boolean } & React.ComponentPropsWithoutRef<"svg">) {
  return (
    <svg
      viewBox={collapsed ? "0 0 16 24" : "0 0 130 24"}
      aria-hidden="true"
      {...props}
    >
      <path
        className="fill-emerald-400"
        d="M16 8a5 5 0 0 0-5-5H5a5 5 0 0 0-5 5v13.927a1 1 0 0 0 1.623.782l3.684-2.93a4 4 0 0 1 2.49-.87H11a5 5 0 0 0 5-5V8Z"
      />
      {!collapsed && (
        <text
          x="22"
          y="17"
          className="fill-zinc-900 dark:fill-white"
          style={{
            fontSize: "14px",
            fontWeight: 600,
            fontFamily: "system-ui, sans-serif",
            letterSpacing: "-0.02em",
          }}
        >
          Care Connect
        </text>
      )}
    </svg>
  );
}
