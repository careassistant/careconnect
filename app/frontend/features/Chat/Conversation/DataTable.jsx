import { RelativeTime } from "../RelativeTime";
import { create_console_log } from "@/console_log";

const console_log = create_console_log(false, "data-table");

function formatHeader(key) {
  return key.replace(/_/g, " ").replace(/\b\w/g, (c) => c.toUpperCase());
}

const ISO_DATETIME = /^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}/;
const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;

function formatValue(value) {
  if (value === null || value === undefined || value === "") return "—";
  const str = String(value);
  if (ISO_DATETIME.test(str) || ISO_DATE.test(str))
    return <RelativeTime className="w-[140px]" textColor="" time={str} />;
  return str;
}

export function DataTable({ data }) {
  // console_log({ data }, 'typeof guard')
  if (!data || typeof data !== "object") return null;

  const entries = Object.entries(data);
  // console_log({ data }, 'entries guard')
  if (entries.length === 0) return null;

  return entries.map(([key, rows]) => {
    console_log({ data, key, rows }, "render");
    if (!Array.isArray(rows) || rows.length === 0) return null;

    const columns = Object.keys(rows[0]);

    return (
      <div key={key} className="mt-2 overflow-x-auto">
        <table className="min-w-full text-left text-xs">
          <thead>
            <tr className="border-b border-zinc-200 dark:border-zinc-600">
              {columns.map((col) => (
                <th
                  key={col}
                  className="whitespace-nowrap px-2 py-1 font-semibold text-zinc-500 dark:text-zinc-400"
                >
                  {formatHeader(col)}
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {rows.map((row, i) => (
              <tr
                key={i}
                className="border-b border-zinc-100 last:border-0 dark:border-zinc-700"
              >
                {columns.map((col) => (
                  <td key={col} className="whitespace-nowrap px-2 py-1">
                    {formatValue(row[col])}
                  </td>
                ))}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    );
  });
}
