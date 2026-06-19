import { ChevronDownIcon } from "@heroicons/react/24/solid";
import i18n from "@/i18n";

export function ScrollToBottom({ onClick }) {
  return (
    <button
      onClick={onClick}
      className="sticky ml-auto mr-[30px] bottom-[200px] right-6 z-10 flex items-center gap-1.5 rounded-full bg-white/60 backdrop-blur-md px-3 py-1.5 shadow-md ring-1 ring-zinc-200/50 hover:bg-white/80 dark:bg-zinc-800/60 dark:ring-zinc-700/50 dark:hover:bg-zinc-800/80 transition-opacity"
    >
      <ChevronDownIcon className="h-4 w-4 text-zinc-500 dark:text-zinc-400" />
      <span className="text-xs font-medium text-zinc-500 dark:text-zinc-400">
        {i18n.t("care_connect.chat.scroll_to_bottom")}
      </span>
    </button>
  );
}
