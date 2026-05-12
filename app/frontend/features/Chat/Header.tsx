export function Header() {
  return (
    <div className="flex items-center gap-3 px-4 py-3 shadow-xs bg-transparent">
      {/* <AIAvatar /> */}
      <div className="px-4">
        <p className="text-sm font-semibold text-zinc-900 dark:text-white">
          Care Connect Assistant
        </p>
        <p className="text-xs text-emerald-500">Online</p>
      </div>
    </div>
  );
}
