import { useEffect, useMemo } from "react";
import { useLocation, useNavigate } from "react-router-dom";
import {
  IdentificationIcon,
  CalendarDaysIcon,
  XMarkIcon,
} from "@heroicons/react/24/solid";
import {
  useCareApp,
  filterCustomersByBookings,
  filterOrdersByStatus,
} from "../CareAppContext";
import { isBookingVisible } from "../BookingPanel/dateRange";
import { useSidebarCollapse } from "@/layouts/AppSidebarLayout";
import { RailIcon } from "./RailIcon";
import { CashRegisterIcon } from "./CashRegisterIcon";
import { QueueIcon } from "./QueueIcon";
import dayjs from "dayjs";

export function RightRail() {
  const location = useLocation();
  const navigate = useNavigate();
  const { customers, orders, providers, bookings } = useCareApp();
  const { collapse } = useSidebarCollapse();

  const isOpen = location.pathname !== "/";

  useEffect(() => {
    if (isOpen) collapse();
  }, [isOpen]);

  const queueCount = useMemo(
    () =>
      filterCustomersByBookings(customers, ["Upcoming", "In session"], (b) => b)
        .size,
    [customers],
  );
  const registerCount = useMemo(
    () => filterOrdersByStatus(orders, "checking_out").size,
    [orders],
  );
  const bookingsCount = useMemo(() => {
    const now = dayjs();
    const horizon = now.add(7, "day");
    return bookings.filter(
      (b) => isBookingVisible(b) && !dayjs(b.starts_at).isBefore(now) && !dayjs(b.starts_at).isAfter(horizon),
    ).size;
  }, [bookings]);

  useEffect(() => {
    if (!isOpen) return;
    function handleKey(e) {
      if (e.key === "Escape") navigate("/");
    }
    document.addEventListener("keydown", handleKey);
    return () => document.removeEventListener("keydown", handleKey);
  }, [isOpen, navigate]);

  return (
    <nav
      className="fixed top-0 right-0 z-20 flex h-screen w-14 flex-col border-l print:hidden"
      style={{
        background: "var(--cc-rail-bg)",
        borderColor: "var(--cc-rail-border)",
      }}
      aria-label="Chat navigation"
    >
      <RailIcon
        to="/queue"
        label="Queue"
        badge={queueCount}
        icon={<QueueIcon className="size-6" />}
      />
      <RailIcon
        to="/register"
        label="Register"
        badge={registerCount}
        icon={<CashRegisterIcon className="size-6" />}
      />
      <RailIcon
        to="/providers"
        label="Providers"
        badge={providers.size}
        icon={<IdentificationIcon className="size-6" />}
      />
      <RailIcon
        to="/bookings"
        label="Bookings"
        badge={bookingsCount}
        icon={<CalendarDaysIcon className="size-6" />}
      />

      <div className="flex-1" />

      {isOpen && (
        <>
          <div
            className="mx-3 my-2 h-px"
            style={{ background: "var(--cc-rail-border)" }}
            aria-hidden="true"
          />
          <button
            type="button"
            aria-label="Close panel"
            title="Close panel"
            onClick={() => navigate("/")}
            className="flex h-16 items-center justify-center transition"
            style={{ color: "var(--cc-rail-icon-muted)" }}
            onMouseEnter={(e) =>
              (e.currentTarget.style.color = "var(--cc-rail-icon-hover)")
            }
            onMouseLeave={(e) =>
              (e.currentTarget.style.color = "var(--cc-rail-icon-muted)")
            }
          >
            <XMarkIcon className="size-6" />
          </button>
        </>
      )}
    </nav>
  );
}
