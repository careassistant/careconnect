import { useState } from "react";
import { useLocation, useParams, Navigate } from "react-router-dom";
import dayjs from "dayjs";
import { Badge } from "@/components/catalyst/badge";
import { Button } from "@/components/catalyst/button";
import { Heading } from "@/components/catalyst/heading";
import { Link } from "@/components/catalyst/link";
import {
  useCatalogService,
  useCatalogProduct,
  useCatalogServiceReport,
  useCatalogProductReport,
  useCurrentUser,
  type ReportDays,
} from "@/features/Catalog/useCatalog";
import { AttendantFrequencyChart } from "@/features/Catalog/AttendantFrequencyChart";

const DAY_OPTIONS: ReportDays[] = [7, 30, 90];

function formatPrice(cents: number): string {
  return new Intl.NumberFormat("en-PH", {
    style: "currency",
    currency: "PHP",
  }).format(cents / 100);
}

function StatTile({ label, value }: { label: string; value: string }) {
  return (
    <div className="rounded-2xl px-4 py-3 cc-input-pill">
      <p className="text-xs" style={{ color: "var(--cc-text-muted, #9ca3af)" }}>
        {label}
      </p>
      <p className="text-lg font-semibold" style={{ color: "var(--cc-text)" }}>
        {value}
      </p>
    </div>
  );
}

export function CatalogShowPage() {
  const { id } = useParams<{ id: string }>();
  const location = useLocation();
  const kind = location.pathname.includes("/products/")
    ? "products"
    : "services";
  const [days, setDays] = useState<ReportDays>(30);

  const { data: me, isLoading: meLoading } = useCurrentUser();
  const currentOrg = me?.organizations?.find((o) => o.current);
  const isAdmin =
    currentOrg?.roles.some((r) => r === "admin" || r === "owner") ?? false;

  const serviceQuery = useCatalogService(kind === "services" ? id! : "");
  const productQuery = useCatalogProduct(kind === "products" ? id! : "");
  const serviceReport = useCatalogServiceReport(
    kind === "services" && isAdmin ? id! : "",
    days,
  );
  const productReport = useCatalogProductReport(
    kind === "products" && isAdmin ? id! : "",
    days,
  );

  const item = kind === "services" ? serviceQuery.data : productQuery.data;
  const itemLoading =
    kind === "services" ? serviceQuery.isLoading : productQuery.isLoading;
  const report = kind === "services" ? serviceReport.data : productReport.data;
  const reportLoading =
    kind === "services" ? serviceReport.isLoading : productReport.isLoading;

  if (!meLoading && !isAdmin) {
    return <Navigate to="/catalogs/services" replace />;
  }

  return (
    <div className="mx-auto max-w-4xl px-4 py-8 space-y-6">
      <div className="flex items-start justify-between gap-4">
        <div>
          <Link
            href={`/catalogs/${kind}`}
            className="text-sm text-zinc-500 data-hover:text-zinc-950 dark:text-zinc-400 dark:data-hover:text-white"
          >
            ← Back to Catalog
          </Link>
          {itemLoading || !item ? (
            <div className="h-6 w-40 bg-zinc-200 dark:bg-zinc-700 rounded animate-pulse mt-2" />
          ) : (
            <>
              <div className="flex items-center gap-3 mt-2">
                <Heading>{item.name}</Heading>
                <Badge color={item.status === "available" ? "green" : "zinc"}>
                  {item.status}
                </Badge>
              </div>
              <p className="text-sm text-zinc-400 font-mono mt-0.5">
                {item.code}
                {"sku" in item && item.sku ? ` · ${item.sku}` : ""}
              </p>
            </>
          )}
        </div>
        {item && (
          <Button outline href={`/catalogs/${kind}/${item.id}/edit`}>
            Edit
          </Button>
        )}
      </div>

      {item && (
        <div className="rounded-2xl px-4 py-4 cc-input-pill space-y-3">
          <div className="flex items-baseline justify-between">
            <span
              className="text-sm"
              style={{ color: "var(--cc-text-muted, #9ca3af)" }}
            >
              Price
            </span>
            <span className="font-medium">{formatPrice(item.price_cents)}</span>
          </div>
          <p className="text-sm" style={{ color: "var(--cc-text)" }}>
            {item.description || "No description"}
          </p>
          <div className="grid grid-cols-3 gap-4 text-sm pt-2 border-t border-zinc-200 dark:border-zinc-700">
            <div>
              <p style={{ color: "var(--cc-text-muted, #9ca3af)" }}>
                Commission
              </p>
              <p className="font-medium">{item.commission_rate}%</p>
            </div>
            <div>
              <p style={{ color: "var(--cc-text-muted, #9ca3af)" }}>
                Max Commission
              </p>
              <p className="font-medium">{item.max_commission_rate}%</p>
            </div>
            <div>
              <p style={{ color: "var(--cc-text-muted, #9ca3af)" }}>
                Max Commission ₱
              </p>
              <p className="font-medium">
                {formatPrice(item.max_commission_amount_cents)}
              </p>
            </div>
          </div>
        </div>
      )}

      <div className="flex items-center gap-1 p-1 rounded-xl bg-zinc-100 dark:bg-zinc-800 w-fit">
        {DAY_OPTIONS.map((option) => (
          <button
            key={option}
            type="button"
            onClick={() => setDays(option)}
            className="px-4 py-1.5 rounded-lg text-sm font-medium transition"
            style={
              days === option
                ? {
                    background: "var(--cc-accent)",
                    color: "var(--cc-accent-text)",
                  }
                : { color: "var(--cc-text)" }
            }
          >
            {option}d
          </button>
        ))}
      </div>

      <div className="grid grid-cols-3 gap-4">
        <StatTile
          label="Orders"
          value={report ? String(report.orders_count) : "—"}
        />
        <StatTile
          label="Revenue"
          value={report ? formatPrice(report.revenue_cents) : "—"}
        />
        <StatTile
          label="Last Ordered"
          value={
            report?.last_ordered_at
              ? dayjs(report.last_ordered_at).format("MMM D, YYYY")
              : "—"
          }
        />
      </div>

      <AttendantFrequencyChart
        frequency={report?.attendant_frequency}
        isLoading={reportLoading || meLoading}
      />

      {item && (
        <p
          className="text-xs"
          style={{ color: "var(--cc-text-muted, #9ca3af)" }}
        >
          Created {dayjs(item.created_at).format("MMM D, YYYY")} · Updated{" "}
          {dayjs(item.updated_at).format("MMM D, YYYY")}
        </p>
      )}
    </div>
  );
}
