import { Route, Routes } from "react-router-dom";
import { CustomerList } from "@/features/Customer/CustomerList";
import { CustomerFormPage } from "@/pages/CustomerFormPage";
import { CustomerDetailPage } from "@/pages/CustomerDetailPage";

export function CustomersPage() {
  return (
    <Routes>
      <Route index element={<CustomerList />} />
      <Route path="new" element={<CustomerFormPage />} />
      <Route path=":id" element={<CustomerDetailPage />} />
      <Route path=":id/edit" element={<CustomerFormPage />} />
    </Routes>
  );
}
