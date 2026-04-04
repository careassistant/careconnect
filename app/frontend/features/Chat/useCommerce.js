import { useMemo, useState } from "react";
import { List } from 'immutable'
import { create_console_log } from '@/console_log'

const console_log = create_console_log(false, 'user-commerce')

export function useCommerce() {
  const [products, setProducts] = useState(new List([]));
  const [orders, setOrders] = useState(new List([]));
  const [invoices, setInvoices] = useState(new List([]));

  return { products, orders, invoices, setOrders, setProducts, setInvoices };
}
