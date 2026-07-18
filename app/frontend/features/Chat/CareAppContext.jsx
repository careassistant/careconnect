import { createContext, useCallback, useContext, useRef, useState } from "react";
import { List } from "immutable";
import { useChannel } from "@/hooks/useChannel";
import { create_console_log } from "@/console_log";

const console_log = create_console_log(true, "care-app-context");

const CareAppContext = createContext(null);

export function updateCollection(collection, idKey = "id") {
  return (existing) => {
    // console_log("updateCollection", { existing: existing.toJS(), collection });

    const incomingById = Object.fromEntries(collection.map((c) => [c[idKey], c]));
    const updated = existing.map((c) => incomingById[c[idKey]] ?? c);
    const existingIds = new Set(existing.map((c) => c[idKey]).toArray());
    const brandNew = collection.filter((c) => !existingIds.has(c[idKey]));

    // console_log("updateCollection", {
    //   incomingById,
    //   updated: updated.toJS(),
    //   existingIds,
    //   brandNew,
    // });

    return updated.concat(brandNew);
  };
}

export function filterCustomersByBookings(
  customers,
  queue_status,
  map = (booking, customer) => [customer.name, booking["queue_id"]].join(" #"),
) {
  const statuses = Array.isArray(queue_status) ? queue_status : [queue_status];
  return customers.flatMap((customer) =>
    (customer.bookings ?? [])
      .filter((b) => statuses.includes(b["queue_status"]))
      .map((b) => map(b, customer)),
  );
}

export function filterOrdersByStatus(orders, order_status) {
  return orders.filter((order) => order.status == order_status);
}

export function filterProvidersByAvailability(providers, availability_status) {
  return providers.filter((pro) => pro.availability == availability_status);
}

export function CareAppProvider({ children }) {
  const [products, setProducts] = useState(new List([]));
  const [orders, setOrders] = useState(new List([]));
  const [invoices, setInvoices] = useState(new List([]));
  const [services, setServices] = useState(new List([]));
  const [customers, setCustomers] = useState(new List([]));
  const [providers, setProviders] = useState(new List([]));
  const [bookings, setBookings] = useState(new List([]));
  const [sessions, setSessions] = useState(new List([]));
  const [cashier, setCashier] = useState(null);
  const [currency, setCurrency] = useState("PHP");
  const [cashierError, setCashierError] = useState(null);
  const [account, setAccount] = useState(null);
  const [thinking, setThinking] = useState(false);
  const [sending, setSending] = useState(null);
  const [ephemeralMsg, setEphemeralMsg] = useState(null);

  const listenersRef = useRef(new Set());
  const chatEditorRef = useRef(null);

  const addBroadcastListener = useCallback((fn) => {
    listenersRef.current.add(fn);
    return () => listenersRef.current.delete(fn);
  }, []);

  const { ref: channelRef, connected: cableConnected } = useChannel("Assistant::ChatChannel", {}, {
    received(data) {
      console_log("received", data);

      if ("catalog_services" in data) setServices(new List(data.catalog_services));
      if ("providers" in data) setProviders(new List(data.providers));
      if ("catalog_products" in data) setProducts(new List(data.catalog_products));
      if ("orders" in data) setOrders(updateCollection(data.orders));
      if ("invoices" in data) setInvoices(updateCollection(data.invoices));
      if ("customers" in data) setCustomers(updateCollection(data.customers));
      if ("sessions" in data) setSessions(updateCollection(data.sessions));
      if ("bookings" in data) setBookings(updateCollection(data.bookings, "event_id"));
      if ("currency" in data) setCurrency(data.currency);
      if ("cashier" in data) setCashier(data.cashier);
      if ("cashier_error" in data) setCashierError(data.cashier_error);
      if ("account" in data) setAccount(data.account);
      if ("thinking" in data) setThinking(!!data.thinking);
      if ("reply" in data && data.reply.role === "user") setSending(null);
      if ("reply" in data) {
        if (data.reply.content?.status === "ephemeral") setEphemeralMsg(data.reply);
        else setEphemeralMsg(null);
      }
      if ("clear_trace" in data) setEphemeralMsg(null);

      listenersRef.current.forEach((fn) => fn(data));
    },
    connected() { console_log("channel-connected"); },
    disconnected() { console_log("channel-disconnected"); },
  });

  const registerChatEditor = useCallback((fn) => {
    chatEditorRef.current = fn;
  }, []);

  const setChatInput = useCallback((text) => {
    chatEditorRef.current?.(text);
  }, []);

  const perform = useCallback((action, data) => {
    channelRef.current?.perform(action, data);
  }, [channelRef]);

  // REST queue mutations (start / cancel / transfer). The controller
  // re-broadcasts the affected records over the chat channel, so the
  // queue refreshes through the same `received` path as everything else.
  const updateSession = useCallback(async (queueId, body) => {
    const token = document.querySelector('meta[name="csrf-token"]')?.content;
    const res = await fetch(`/api/sessions/${queueId}`, {
      method: "PATCH",
      credentials: "same-origin",
      headers: { "Content-Type": "application/json", "X-CSRF-Token": token },
      body: JSON.stringify(body),
    });
    if (!res.ok)
      throw await res.json().catch(() => ({ error: "request_failed" }));
    return res.json();
  }, []);

  return (
    <CareAppContext.Provider
      value={{
        products,
        setProducts,
        orders,
        setOrders,
        invoices,
        setInvoices,
        services,
        setServices,
        customers,
        setCustomers,
        providers,
        setProviders,
        bookings,
        setBookings,
        cashier,
        setCashier,
        currency,
        setCurrency,
        cashierError,
        setCashierError,
        perform,
        updateSession,
        addBroadcastListener,
        cableConnected,
        account,
        thinking,
        sending,
        setSending,
        ephemeralMsg,
        registerChatEditor,
        setChatInput,
      }}
    >
      {children}
    </CareAppContext.Provider>
  );
}

export function useCareApp() {
  return useContext(CareAppContext);
}
