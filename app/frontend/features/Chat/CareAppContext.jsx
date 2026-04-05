import { createContext, useContext, useState } from "react"
import { List } from 'immutable'

const CareAppContext = createContext(null)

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
