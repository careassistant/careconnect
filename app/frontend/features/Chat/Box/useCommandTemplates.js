import { useMemo, useState } from "react";
import { List } from 'immutable'

// const DEFAULT_SERVICES = ["haircut", "hair color", "massage"];

function filterCustomersByBookings(customers, queue_status) {
  return customers
    .flatMap(customer =>
      customer.bookings
        .filter(b => b["Queue status"] === queue_status)
        .map(b => ([ customer.name, b["Queue ID"] ].join(' ')))
    )
    .toJS()
}

export function useCommandTemplates() {
  const [services, setServices] = useState(new List([]));
  const [customers, setCustomers] = useState(new List([]));

  const commandTemplates = useMemo(
    () => [
      ...(customers.size > 0
        ? [
            {
              segments: [
                { type: "literal", text: "start " },
                { type: "slot", name: "service", options: services.map(service => service.name).toJS() },
                { type: "literal", text: " session " },
                {
                  type: "slot",
                  name: "customer",
                  options: filterCustomersByBookings(customers, "Upcoming")
                },
              ],
            },
          ]
        : []),
      {
        segments: [
          { type: "literal", text: "queue new customer " },
          { type: "slot", name: "customer", options: [] },
        ],
      },
    ],
    [services, customers],
  );

  return { commandTemplates, services, setServices, customers, setCustomers };
}
