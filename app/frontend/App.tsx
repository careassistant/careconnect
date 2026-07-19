import { Outlet, Route, Routes } from "react-router-dom";

import { AppSidebarLayout } from "@/layouts/AppSidebarLayout";
import { AppSidebar } from "@/layouts/AppSidebar";
import { Logo } from "@/layouts/Logo";
import { Providers } from "@/providers";

import { ChatPage } from "@/pages/ChatPage";
import { DashboardPage } from "@/pages/DashboardPage";
import { ProviderPage } from "@/pages/ProviderPage";
import { ProviderDashboardPage } from "@/pages/ProviderDashboardPage";
import { ProviderFormPage } from "@/pages/ProviderFormPage";
import { WorkingHoursPage } from "@/pages/WorkingHoursPage";
import { ProviderPayoutsPage } from "@/pages/ProviderPayoutsPage";
import { ProviderPayoutDetailPage } from "@/pages/ProviderPayoutDetailPage";
import { CatalogPage } from "@/pages/CatalogPage";
import { CatalogShowPage } from "@/pages/CatalogShowPage";
import { CustomersPage } from "@/pages/CustomersPage";
import { ServiceFormPage } from "@/pages/ServiceFormPage";
import { ProductFormPage } from "@/pages/ProductFormPage";
import { AccountSettingsPage } from "@/pages/AccountSettingsPage";
import { OrderPaymentPanel } from "@/features/Chat/OrderPaymentPanel";
import { InvoicePanel } from "@/features/Chat/InvoicePanel";
import { OrderCheckoutPanel } from "@/features/Chat/OrderCheckoutPanel";
import { QueuePanel } from "@/features/Chat/QueuePanel";
import { OrdersPanel } from "@/features/Chat/OrdersPanel";
import { ProvidersPanel } from "@/features/Chat/ProvidersPanel";
import { BookingPanel } from "@/features/Chat/BookingPanel";
import { CareAppProvider } from "@/features/Chat/CareAppContext";
import { BiometricEnrollmentModal } from "@/features/Auth/BiometricEnrollmentModal";

function AppShell() {
  return (
    <Providers>
      <CareAppProvider>
        <AppSidebarLayout
          sidebar={<AppSidebar />}
          navbar={<Logo className="h-6" />}
        >
          <Outlet />
        </AppSidebarLayout>
        <BiometricEnrollmentModal />
      </CareAppProvider>
    </Providers>
  );
}

export default function App() {
  return (
    <Routes>
      <Route element={<AppShell />}>
        <Route path="/" element={<ChatPage />}>
          <Route path="queue" element={<QueuePanel />} />
          <Route path="register" element={<OrdersPanel />} />
          <Route path="providers" element={<ProvidersPanel />} />
          <Route path="bookings" element={<BookingPanel />} />
          <Route path="checkout/:orderIds" element={<OrderCheckoutPanel />} />
          <Route
            path="checkout/:orderIds/payment"
            element={<OrderPaymentPanel />}
          />
          <Route path="invoice/:invoiceId" element={<InvoicePanel />} />
        </Route>
        <Route path="/dashboards" element={<DashboardPage />} />
        <Route path="/providers/page" element={<ProviderPage />} />
        <Route path="/providers/new" element={<ProviderFormPage />} />
        <Route path="/providers/:id/edit" element={<ProviderFormPage />} />
        <Route path="/providers/:id" element={<ProviderDashboardPage />} />
        <Route
          path="/providers/:id/working-hours"
          element={<WorkingHoursPage />}
        />
        <Route
          path="/providers/:id/payouts"
          element={<ProviderPayoutsPage />}
        />
        <Route
          path="/providers/:id/payouts/:receipt"
          element={<ProviderPayoutDetailPage />}
        />
        <Route path="/customers/*" element={<CustomersPage />} />
        <Route path="/catalogs" element={<CatalogPage />} />
        <Route path="/catalogs/services" element={<CatalogPage />} />
        <Route path="/catalogs/products" element={<CatalogPage />} />
        <Route path="/catalogs/services/new" element={<ServiceFormPage />} />
        <Route
          path="/catalogs/services/:id/edit"
          element={<ServiceFormPage />}
        />
        <Route path="/catalogs/products/new" element={<ProductFormPage />} />
        <Route
          path="/catalogs/products/:id/edit"
          element={<ProductFormPage />}
        />
        <Route path="/catalogs/services/:id" element={<CatalogShowPage />} />
        <Route path="/catalogs/products/:id" element={<CatalogShowPage />} />
        <Route path="/account/settings" element={<AccountSettingsPage />} />
      </Route>
    </Routes>
  );
}
