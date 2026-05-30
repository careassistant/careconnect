import { useMemo } from "react";
import { create_console_log } from "@/console_log";
import {
  useCareApp,
  filterCustomersByBookings,
  filterProvidersByAvailability,
} from "../CareAppContext";

const console_log = create_console_log(true, "use-command-templates");

function waitingCustomersCommandTemplates({
  waiting_customers,
  services,
  available_providers,
}) {
  if (available_providers.length == 0) return [];

  const walk_in_customers = [
    {
      segments: [
        { type: "literal", text: "start " },
        {
          type: "slot",
          name: "new customer name",
          options: [],
          freeform: true,
        },
        { type: "literal", text: " " },
        {
          type: "slot",
          name: "service",
          options: services.map((service) => [service.name].join(" ")).toJS(),
        },
        { type: "literal", text: " with " },
        {
          type: "slot",
          name: "provider",
          options: available_providers,
        }
      ],
    },
  ];

  if (waiting_customers.length == 0) return walk_in_customers;

  return [
    {
      segments: [
        { type: "literal", text: "start " },
        {
          type: "slot",
          name: "customer",
          options: waiting_customers,
        },
        { type: "literal", text: " " },
        {
          type: "slot",
          name: "service",
          options: services.map((service) => [service.name].join(" ")).toJS(),
        },
        { type: "literal", text: " with " },
        {
          type: "slot",
          name: "provider",
          options: available_providers,
        }
      ],
    },
    ...walk_in_customers,
    {
      segments: [
        { type: "literal", text: "transfer " },
        {
          type: "slot",
          name: "customer",
          options: waiting_customers,
        },
        { type: "literal", text: " to " },
        {
          type: "slot",
          name: "provider",
          options: available_providers,
        }
      ],
    },
    {
      segments: [
        { type: "literal", text: "cancel queued " },
        {
          type: "slot",
          name: "customer",
          options: waiting_customers,
        }
      ],
    }
  ];
}

function inSessionCustomersCommandTemplates({ in_session_customers }) {
  if (in_session_customers.length == 0) return [];

  return [
    {
      segments: [
        { type: "literal", text: "finish the session for " },
        { type: "slot", name: "customer", options: in_session_customers },
      ],
    },
  ];
}

function ordersCommandTemplates({ orders, services, products }) {
  if (orders.length == 0) return [];

  return [
    {
      segments: [
        { type: "literal", text: "add product " },
        {
          type: "slot",
          name: "product",
          options: products
            .map((product) => [product.name, product.id].join(" #"))
            .toJS(),
        },
        { type: "literal", text: " x " },
        { type: "slot", name: "qty", options: ["1", "2", "3"], freeform: true },
        { type: "literal", text: " to " },
        {
          type: "slot",
          name: "order",
          options: orders.map((order) =>
            [order.receipt_number, order.customer.name].join(" "),
          ),
        },
      ],
    },
    {
      segments: [
        { type: "literal", text: "add service " },
        {
          type: "slot",
          name: "service",
          options: services
            .map((service) => [service.name, service.id].join(" #"))
            .toJS(),
        },
        { type: "literal", text: " x " },
        { type: "slot", name: "qty", options: ["1", "2", "3"], freeform: true },
        { type: "literal", text: " to " },
        {
          type: "slot",
          name: "order",
          options: orders.map((order) =>
            [order.receipt_number, order.customer.name].join(" "),
          ),
        },
      ],
    },
    {
      segments: [
        { type: "literal", text: "add " },
        {
          type: "slot",
          name: "line item",
          options: ["tax", "discount", "voucher"],
        },
        { type: "literal", text: " " },
        {
          type: "slot",
          name: "amount",
          options: ["3%", "5%", "10%", "12%"],
          freeform: true,
        },
        { type: "literal", text: " to " },
        {
          type: "slot",
          name: "order",
          options: orders.map((order) =>
            [order.receipt_number, order.customer.name].join(" "),
          ),
        },
      ],
    },
    {
      segments: [
        { type: "literal", text: "add " },
        {
          type: "slot",
          name: "item",
          options: ["fee", "penalty", "surcharge", "tip"],
        },
        { type: "literal", text: " " },
        {
          type: "slot",
          name: "amount",
          options: ["10.00", "20.00", "30.00"],
          freeform: true,
        },
        { type: "literal", text: " to " },
        {
          type: "slot",
          name: "order",
          options: orders.map((order) =>
            [order.receipt_number, order.customer.name].join(" "),
          ),
        },
      ],
    },
  ];
}

function enqueueCustomerTemplates({ providers }) {
  return [
    {
      segments: [
        { type: "literal", text: "queue new customer " },
        { type: "slot", name: "customer name", options: [], freeform: true },
      ],
    },
    {
      segments: [
        { type: "literal", text: "queue new customer " },
        { type: "slot", name: "customer name", options: [], freeform: true },
        { type: "literal", text: " for " },
        { type: "slot", name: "provider", options: providers },
      ],
    },
    {
      segments: [
        { type: "literal", text: "queue customer " },
        { type: "slot", name: "customer name", options: [], freeform: true },
      ],
    },
    {
      segments: [
        { type: "literal", text: "queue customer " },
        { type: "slot", name: "customer name", options: [], freeform: true },
        { type: "literal", text: " for " },
        { type: "slot", name: "provider", options: providers },
      ],
    },
  ];
}

export function useCommandTemplates() {
  const { services, customers, providers, orders, products } = useCareApp();

  const waiting_customers = filterCustomersByBookings(
    customers,
    "Upcoming",
  ).toJS();
  const in_session_customers = filterCustomersByBookings(
    customers,
    "In session",
  ).toJS();
  const available_providers = filterProvidersByAvailability(
    providers,
    "available",
  )
    .map((pro) => [pro.name, pro.id].join(" #"))
    .toJS();

  const all_providers = providers.map((pro) => [pro.name, pro.id].join(" #")).toJS()

  const commandTemplates = useMemo(
    () => [
      ...waitingCustomersCommandTemplates({
        waiting_customers,
        services,
        available_providers,
      }),
      ...inSessionCustomersCommandTemplates({ in_session_customers }),
      ...ordersCommandTemplates({ orders: orders.toJS(), services, products }),
      ...enqueueCustomerTemplates({ providers: all_providers }),
    ],
    [services, customers, providers, orders],
  );

  console_log({
    customers: customers.toJS(),
    waiting_customers,
    in_session_customers,
    available_providers,
    orders,
    commandTemplates,
  });

  return { commandTemplates };
}
