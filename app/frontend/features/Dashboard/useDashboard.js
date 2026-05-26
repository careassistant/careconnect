import { useQuery, useInfiniteQuery } from "@tanstack/react-query";

function csrfToken() {
  return document.querySelector('meta[name="csrf-token"]')?.content;
}

async function apiFetch(url) {
  const res = await fetch(url, {
    headers: { Accept: "application/json", "X-CSRF-Token": csrfToken() },
    credentials: "same-origin",
  });
  if (!res.ok) throw new Error(`${res.status}`);
  return res.json();
}

export function useSessionsSummary() {
  return useQuery({
    queryKey: ["dashboard", "sessions-summary"],
    queryFn: () => apiFetch("/api/sessions/summary"),
  });
}

export function useInvoicesSummary() {
  return useQuery({
    queryKey: ["dashboard", "invoices-summary"],
    queryFn: () => apiFetch("/api/invoices/summary"),
  });
}

export function useRecentInvoices(period) {
  return useInfiniteQuery({
    queryKey: ["dashboard", "invoices", period],
    queryFn: ({ pageParam }) => {
      const params = new URLSearchParams({ period, per_page: "10" });
      if (pageParam) params.set("before", pageParam);
      return apiFetch(`/api/invoices?${params}`);
    },
    initialPageParam: null,
    getNextPageParam: (lastPage) => {
      if (lastPage.length < 10) return undefined;
      return lastPage[lastPage.length - 1].created_at;
    },
  });
}
