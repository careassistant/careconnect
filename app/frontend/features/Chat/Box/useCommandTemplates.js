import { useMemo, useState } from "react";
import { List } from 'immutable'
import { create_console_log } from '@/console_log'

const console_log = create_console_log(false, 'use-command-templates')

// const DEFAULT_SERVICES = ["haircut", "hair color", "massage"];

function filterCustomersByBookings(customers, queue_status) {
  return customers
    .flatMap(customer =>
      customer.bookings
        .filter(b => b["Queue status"] === queue_status)
        .map(b => ([ customer.name, b["Queue ID"] ].join(' ')))
    )
}

export function useCommandTemplates() {
  const [services, setServices] = useState(new List([]));
  const [customers, setCustomers] = useState(new List([]));
  const [providers, setProviders] = useState(new List([]));

  const waiting_customers = filterCustomersByBookings(customers, "Upcoming").toJS()
  const in_session_customers = filterCustomersByBookings(customers, "In session").toJS()
  const available_providers = providers.map( pro => [pro.name, pro.code].join(' ')).toJS()

  console_log({waiting_customers, in_session_customers})

  const commandTemplates = useMemo(
    () => [
      ...(waiting_customers.length > 0
        ? [
            {
              segments: [
                { type: "literal", text: "start a " },
                { type: "slot", name: "service", options: services.map(service => service.name).toJS() },
                { type: "literal", text: " session with " },
                {
                  type: "slot",
                  name: "customer",
                  options: waiting_customers
                },
                { type: "literal", text: " for " },
                {
                  type: "slot",
                  name: "provider",
                  options: available_providers
                },
              ],
            },
          ]
        : []),
      ...(in_session_customers.length > 0
        ? [
            {
              segments: [
                { type: "literal", text: "finish the session for " },
                { type: "slot", name: "customer", options: in_session_customers },
              ],
            },
          ]
        : []),
      {
        segments: [
          { type: "literal", text: "queue a new customer " },
          { type: "slot", name: "name", options: [] },
        ],
      },
      {
        segments: [
          { type: "literal", text: "enqueue a new customer " },
          { type: "slot", name: "name", options: [] },
          { type: "literal", text: " for " },
          { type: "slot", name: "provider", options: available_providers },
        ],
      },
    ],
    [services, customers, providers],
  );

  return { commandTemplates, services, setServices, customers, setCustomers, providers, setProviders };
}
