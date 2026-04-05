import { createContext, useContext, useState } from "react"
import { List } from 'immutable'

const CareAppContext = createContext(null)

export function filterCustomersByBookings(customers, queue_status, map = (booking, customer) => ([ customer.name, booking["Queue ID"] ].join(' ')) ) {
  const statuses = Array.isArray(queue_status) ? queue_status : [queue_status]
  return customers
    .flatMap(customer =>
      customer.bookings
        .filter(b => statuses.includes(b["Queue status"]))
        .map(b => map(b, customer))
    )
}

export function filterOrdersByStatus(orders, order_status) {
  return orders.filter(order => order.status == order_status )
}

export function filterProvidersByAvailability(providers, availability_status) {
  return providers.filter(pro => pro.availability == availability_status )
}

export function CareAppProvider({ children }) {
  const [products, setProducts] = useState(new List([]))
  const [orders, setOrders] = useState(new List([]))
  const [invoices, setInvoices] = useState(new List([]))
  const [services, setServices] = useState(new List([]))
  const [customers, setCustomers] = useState(new List([]))
  const [providers, setProviders] = useState(new List([]))

  return (
    <CareAppContext.Provider value={{
      products, setProducts,
      orders, setOrders,
      invoices, setInvoices,
      services, setServices,
      customers, setCustomers,
      providers, setProviders,
    }}>
      {children}
    </CareAppContext.Provider>
  )
}

export function useCareApp() {
  return useContext(CareAppContext)
}
