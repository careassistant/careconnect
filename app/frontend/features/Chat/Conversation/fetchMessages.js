export const PAGE_SIZE = 20;

function csrfToken() {
  return document.querySelector('meta[name="csrf-token"]')?.content;
}

export async function fetchMessages({ pageParam }) {
  const params = new URLSearchParams({ limit: String(PAGE_SIZE) });
  if (pageParam > 0) params.set("earlier_time", pageParam);

  const res = await fetch(`/api/assistant/messages?${params}`, {
    headers: {
      Accept: "application/json",
      "X-CSRF-Token": csrfToken(),
    },
    credentials: "same-origin",
  });

  if (!res.ok) throw new Error(`Failed to load messages: ${res.status}`);
  return res.json();
}
