import { useMemo } from "react";
import { create_console_log } from "@/console_log";
import {
  useCareApp,
  filterCustomersByBookings,
  filterProvidersByAvailability,
} from "../CareAppContext";

const console_log = create_console_log(false, "use-command-templates");

// providerCodePattern is unanchored to the trailing literal — tentative_bookings
// options embed a "(schedule)" parenthetical between the code and the
// following literal (e.g. "...#Q1 (Jul 15, 2026 10:00 AM - 11:00 AM) to "),
// so an end-anchored pattern would never match. Each template has exactly
// one slot of the relevant prefix, so an unanchored first-match is safe.
export const DATE_TIME_TEMPLATES = [
  {
    slotName: "date & time",
    prefixPattern: /^book .+ with .+ for /,
    providerCodePattern: /#(P[A-Za-z0-9]+)/,
    providerSource: "text",
  },
  {
    slotName: "new date & time",
    prefixPattern: /^reschedule booking .+ to /,
    providerCodePattern: /#(Q[A-Za-z0-9]+)/,
    providerSource: "booking",
  },
];

// WARN: command templates that require checkedin cashier

function unAssignedWaitingCustomersCommandTemplates({
  waiting_customers,
  services,
  available_providers,
}) {
  if (available_providers.length == 0) return [];

  const walk_in_customers = [
    {
      segments: [
        { type: "literal", text: "start new customer " },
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
          options: services.map((service) => [service.name, service.id].join(" #")).toJS(),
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
          options: services.map((service) => [service.name, service.id].join(" #")).toJS(),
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
        options: services.map((service) => [service.name, service.id].join(" #")).toJS(),
      },
      { type: "literal", text: ` with ${queue[1]}` }
    ],
  } ))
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
            [order.receipt_number, order.customer.name, `#${order.id}`].join(" "),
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
            [order.receipt_number, order.customer.name, `#${order.id}`].join(" "),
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
            [order.receipt_number, order.customer.name, `#${order.id}`].join(" "),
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
            [order.receipt_number, order.customer.name, `#${order.id}`].join(" "),
          ),
        },
      ],
    },
  ];
}

// NOTE: below are command templates that we don't require checkedin cashier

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

function enqueueCustomerTemplates({ providers }) {
  return [
    {
      segments: [
        { type: "literal", text: "queue customer " },
        { type: "slot", name: "customer name", options: [], freeform: true },
        { type: "literal", text: " for " },
        { type: "slot", name: "provider", options: providers },
      ],
    },
    // Optional-phone variant: a separate template surfaces the contact number
    // slot so staff can supply it (enabling de-dup) without making it required.
    {
      segments: [
        { type: "literal", text: "queue customer " },
        { type: "slot", name: "customer name", options: [], freeform: true },
        { type: "literal", text: " " },
        { type: "slot", name: "contact number", options: [], freeform: true },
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
        { type: "slot", name: "reason", options: ["late", "absent", "sick", "emergency leave"] },
      ],
    },
  ];
}

function customerUtilsTemplates() {
  return [
    {
      segments: [
        { type: "literal", text: "new customer " },
        { type: "slot", name: "first name last name", options: [], freeform: true },
        { type: "literal", text: " " },
        { type: "slot", name: "contact number", options: [], freeform: true  },
      ],
    },
  ];
}

function bookAppointmentTemplate({ customers, providers }) {
  if (customers.length == 0 || providers.length == 0) return [];

  return [
    {
      segments: [
        { type: "literal", text: "book " },
        { type: "slot", name: "customer", options: [], freeform: true },
        { type: "literal", text: " with " },
        { type: "slot", name: "provider", options: providers },
        { type: "literal", text: " for " },
        { type: "slot", name: "date & time", options: [], freeform: true },
      ],
    },
    // Optional-phone variant: mirrors enqueueCustomerTemplates — lets staff
    // supply a contact number for a brand-new customer (enabling de-dup)
    // without making it required.
    {
      segments: [
        { type: "literal", text: "book " },
        { type: "slot", name: "customer", options: [], freeform: true },
        { type: "literal", text: " " },
        { type: "slot", name: "contact number", options: [], freeform: true },
        { type: "literal", text: " with " },
        { type: "slot", name: "provider", options: providers },
        { type: "literal", text: " for " },
        { type: "slot", name: "date & time", options: [], freeform: true },
      ],
    },
  ];
}

function cancelBookingTemplate({ tentative_bookings }) {
  if (tentative_bookings.length == 0) return [];

  return [
    {
      segments: [
        { type: "literal", text: "cancel booking " },
        { type: "slot", name: "booking", options: tentative_bookings },
      ],
    },
  ];
}

function rescheduleBookingTemplate({ tentative_bookings }) {
  if (tentative_bookings.length == 0) return [];

  return [
    {
      segments: [
        { type: "literal", text: "reschedule booking " },
        { type: "slot", name: "booking", options: tentative_bookings },
        { type: "literal", text: " to " },
        { type: "slot", name: "new date & time", options: [], freeform: true },
      ],
    },
  ];
}

function checkInBookingTemplate({ tentative_bookings }) {
  if (tentative_bookings.length == 0) return [];

  return [
    {
      segments: [
        { type: "literal", text: "check in booking " },
        { type: "slot", name: "booking", options: tentative_bookings },
      ],
    },
  ];
}

function showBookedCustomersTemplate() {
  return [
    {
      segments: [{ type: "literal", text: "show booked customers" }],
    },
  ];
}

function bookingsForCustomerTemplate() {
  return [
    {
      segments: [
        { type: "literal", text: "show bookings for " },
        { type: "slot", name: "customer", options: [], freeform: true },
      ],
    },
  ];
}

function bookingsWithProviderTemplate({ providers }) {
  if (providers.length == 0) return [];

  return [
    {
      segments: [
        { type: "literal", text: "show bookings with " },
        { type: "slot", name: "provider", options: providers },
      ],
    },
  ];
}

export function useCommandTemplates() {
  const { account, cashier, services, customers, providers, orders, products } = useCareApp();

  const unassigned_waiting_customers = filterCustomersByBookings(
    customers.filter((c) => c.bookings?.every((b) => !b.pro_code)),
    "Upcoming",
  ).toJS();

  const assigned_waiting_customers = filterCustomersByBookings(
    customers.filter((c) => c.bookings?.every((b) => b.pro_code)),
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

  const all_customers = customers.map((c) => [c.name, c.id].join(" #")).toJS();

  const tentative_bookings = filterCustomersByBookings(
    customers,
    "Tentative",
    (booking, customer) => [customer.name, booking.queue_id].join(" #") + ` (${booking.schedule})`,
  ).toJS();

  const checkedInCashier = account && cashier;

  const checkedInCashierCommandTemplates = useMemo(
    () => {
      if (!checkedInCashier) return [];

      return ( [
        ...unAssignedWaitingCustomersCommandTemplates({
          waiting_customers: unassigned_waiting_customers,
          services,
          available_providers,
        }),

        ...assignedWaitingCustomersCommandTemplates({
          waiting_customers: assigned_waiting_customers,
          services,
          available_providers,
        }),

        ...inSessionCustomersCommandTemplates({ in_session_customers }),

        ...ordersCommandTemplates({ orders: orders.filter(o => (o.status == 'checking_out')).toJS(), services, products }),
      ] )
    },
    [account, cashier, services, customers, providers, orders],
  );

  const commandTemplates = useMemo(
    () => [
      ...cancelQueuedCustomerTemplate({
        waiting_customers: waiting_customers
      }),

      ...transferQueuedCustomerTemplate({
        waiting_customers: waiting_customers,
        available_providers
      }),

      ...enqueueCustomerTemplates({ providers: all_providers }),

      ...markProviderAttendance({ providers: all_providers }),

      ...customerUtilsTemplates(),

      ...bookAppointmentTemplate({ customers: all_customers, providers: all_providers }),

      ...cancelBookingTemplate({ tentative_bookings }),

      ...rescheduleBookingTemplate({ tentative_bookings }),

      ...checkInBookingTemplate({ tentative_bookings }),

      ...showBookedCustomersTemplate(),

      ...bookingsForCustomerTemplate(),

      ...bookingsWithProviderTemplate({ providers: all_providers }),
    ],
    [account, cashier, services, customers, providers, orders],
  );

  const allCommandTemplates = useMemo(
    () => [
      ...[
        {
          segments: [
            { type: "literal", text: "queue customer " },
            { type: "slot", name: "customer name", options: [], freeform: true },
          ],
        },
      ],
      ...checkedInCashierCommandTemplates,
      ...commandTemplates,
    ],
    [commandTemplates, checkedInCashierCommandTemplates],
  );

  console_log({
    customers: customers.toJS(),
    unassigned_waiting_customers,
    assigned_waiting_customers: assignedWaitingCustomersCommandTemplates({
      waiting_customers: assigned_waiting_customers,
      services,
      available_providers,
    }),
    in_session_customers,
    available_providers,
    orders,
    commandTemplates: allCommandTemplates,
  });

  return { commandTemplates: allCommandTemplates };
}
