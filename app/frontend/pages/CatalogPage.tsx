import { useState } from "react";
import { useNavigate, useLocation } from "react-router-dom";
import { Button } from "@/components/catalyst/button";
import { Heading } from "@/components/catalyst/heading";
import { Input } from "@/components/catalyst/input";
import { CatalogList } from "@/features/Catalog/CatalogList";
import {
  useCatalogServices,
  useCatalogProducts,
  useIsAdmin,
  useDeleteService,
  useDeleteProduct,
} from "@/features/Catalog/useCatalog";

type Tab = "services" | "products";

export function CatalogPage() {
  const location = useLocation();
  const tab: Tab = location.pathname.endsWith("/products")
    ? "products"
    : "services";
  const [q, setQ] = useState("");
  const navigate = useNavigate();
  const isAdmin = useIsAdmin();

  const {
    data: services = [],
    isLoading: loadingServices,
    error: servicesError,
  } = useCatalogServices(q || undefined);
  const {
    data: products = [],
    isLoading: loadingProducts,
    error: productsError,
  } = useCatalogProducts(q || undefined);

  const deleteService = useDeleteService();
  const deleteProduct = useDeleteProduct();

  const isLoading = tab === "services" ? loadingServices : loadingProducts;
  const error = tab === "services" ? servicesError : productsError;
  const items = tab === "services" ? services : products;

  function handleEdit(id: number) {
    if (tab === "services") navigate(`/catalogs/services/${id}/edit`);
    else navigate(`/catalogs/products/${id}/edit`);
  }

  function handleDelete(id: number) {
    if (tab === "services") deleteService.mutate(id);
    else deleteProduct.mutate(id);
  }

  return (
    <div className="mx-auto max-w-4xl px-4 py-8 space-y-6">
      <div className="flex items-center justify-between">
        <Heading>Catalog</Heading>
        {isAdmin && (
          <Button
            onClick={() =>
              navigate(
                tab === "services"
                  ? "/catalogs/services/new"
                  : "/catalogs/products/new",
              )
            }
          >
            + New Item
          </Button>
        )}
      </div>

      <div className="flex items-center gap-1 p-1 rounded-xl bg-zinc-100 dark:bg-zinc-800 w-fit">
        {(["services", "products"] as Tab[]).map((t) => (
          <button
            key={t}
            type="button"
            aria-label={t}
            onClick={() => {
              setQ("");
              navigate(`/catalogs/${t}`);
            }}
            className="px-4 py-1.5 rounded-lg text-sm font-medium capitalize transition"
            style={
              tab === t
                ? {
                    background: "var(--cc-accent)",
                    color: "var(--cc-accent-text)",
                  }
                : { color: "var(--cc-text)" }
            }
          >
            {t}
          </button>
        ))}
      </div>

      <Input
        placeholder="Search by name or code…"
        value={q}
        onChange={(e) => setQ(e.target.value)}
      />

      {isLoading && (
        <p className="text-sm text-zinc-500 py-8 text-center">Loading…</p>
      )}
      {error && (
        <p className="text-sm text-red-500 py-8 text-center">
          Failed to load {tab}.
        </p>
      )}
      {!isLoading && !error && (
        <CatalogList
          items={items}
          kind={tab}
          isAdmin={isAdmin}
          onEdit={handleEdit}
          onDelete={handleDelete}
        />
      )}
    </div>
  );
}
