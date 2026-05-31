import { useMemo } from "react";
import { create_console_log } from "@/console_log";
import {
  useCareApp,
  filterCustomersByBookings,
  filterProvidersByAvailability,
} from "../CareAppContext";

const console_log = create_console_log(false, "use-command-templates");

function unAssignedWaitingCustomersCommandTemplates({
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
  ];
}

function assignedWaitingCustomersCommandTemplates({
  waiting_customers,
  services,
  available_providers,
}) {
  if (available_providers.length == 0 || waiting_customers.length == 0) return [];

  return waiting_customers.map(( queue ) => ({
    segments: [
      { type: "literal", text: `start ${queue[0]} ` },
      {
        type: "slot",
        name: "service",
        options: services.map((service) => [service.name].join(" ")).toJS(),
      },
      { type: "literal", text: ` with ${queue[1]}` }
    ],
  } ))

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
        }
      ],
    },
  ];
}

function cancelQueuedCustomerTemplate({ waiting_customers }) {
  if (waiting_customers.length == 0) return [];

  return [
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

function transferQueuedCustomerTemplate({ waiting_customers, available_providers }) {
  if (waiting_customers.length == 0) return [];

  return [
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

function markProviderAttendance({ providers }) {
  return [
    {
      segments: [
        { type: "literal", text: "attendance: " },
        { type: "slot", name: "provider", options: providers },
        { type: "literal", text: " is " },
        { type: "slot", name: "reason", options: ["late", "absent", "sick", "unavailable", "emergency leave"] },
      ],
    },
  ];
}

export function useCommandTemplates() {
  const { services, customers, providers, orders, products } = useCareApp();

  const unassigned_waiting_customers = filterCustomersByBookings(
    customers.filter((c) => c.bookings.every((b) => !b.pro_code)),
    "Upcoming",
  ).toJS();

  const assigned_waiting_customers = filterCustomersByBookings(
    customers.filter((c) => c.bookings.every((b) => b.pro_code)),
    "Upcoming",
    (booking, customer) => [
      [customer.name, booking.queue_id].join(" #"),
      [booking.pro_full_name, booking.pro_code].join(" #")
    ]
  ).toJS();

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
      ...assignedWaitingCustomersCommandTemplates({
        waiting_customers: assigned_waiting_customers,
        services,
        available_providers,
      }),

      ...unAssignedWaitingCustomersCommandTemplates({
        waiting_customers: unassigned_waiting_customers,
        services,
        available_providers,
      }),

      ...inSessionCustomersCommandTemplates({ in_session_customers }),
      ...ordersCommandTemplates({ orders: orders.toJS(), services, products }),
      ...enqueueCustomerTemplates({ providers: all_providers }),

      ...cancelQueuedCustomerTemplate({
        waiting_customers: waiting_customers
      }),
      ...transferQueuedCustomerTemplate({
        waiting_customers: waiting_customers,
        available_providers
      }),

      ...markProviderAttendance({ providers: all_providers }),
    ],
    [services, customers, providers, orders],
  );

  console_log({
    customers: customers.toJS(),
    unassigned_waiting_customers,
    assigned_waiting_customers,
    in_session_customers,
    available_providers,
    orders,
    commandTemplates,
  });

  return { commandTemplates };
}
