import i18n from "@/i18n";

export function LoadOlderMessages({ onClick, loading }) {
  return (
    <button
      onClick={onClick}
      disabled={loading}
      className="text-sm text-gray-500 hover:text-gray-700 dark:text-gray-400 dark:hover:text-gray-200"
    >
      {loading
        ? i18n.t("care_connect.chat.loading")
        : i18n.t("care_connect.chat.load_older_messages")}
    </button>
  );
}
