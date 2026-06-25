import { useState } from "react";
import { useNavigate, useLocation } from "react-router-dom";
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
  const tab: Tab = location.pathname.endsWith("/products") ? "products" : "services";
  const [q, setQ] = useState("");
  const navigate = useNavigate();
  const isAdmin = useIsAdmin();

  const { data: services = [], isLoading: loadingServices, error: servicesError } =
    useCatalogServices(q || undefined);
  const { data: products = [], isLoading: loadingProducts, error: productsError } =
    useCatalogProducts(q || undefined);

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
        <h1 className="text-xl font-semibold text-zinc-900 dark:text-white">Catalog</h1>
        {isAdmin && (
          <button
            type="button"
            aria-label="New item"
            onClick={() =>
              navigate(tab === "services" ? "/catalogs/services/new" : "/catalogs/products/new")
            }
            className="rounded-lg bg-zinc-900 px-4 py-2 text-sm font-medium text-white hover:bg-zinc-700"
          >
            + New Item
          </button>
        )}
      </div>

      <div className="flex gap-2 border-b border-zinc-200 dark:border-zinc-700">
        {(["services", "products"] as Tab[]).map((t) => (
          <button
            key={t}
            type="button"
            aria-label={t}
            onClick={() => {
              setQ("");
              navigate(`/catalogs/${t}`);
            }}
            className={[
              "px-4 py-2 text-sm font-medium capitalize",
              tab === t
                ? "border-b-2 border-zinc-900 dark:border-white text-zinc-900 dark:text-white"
                : "text-zinc-500 hover:text-zinc-700",
            ].join(" ")}
          >
            {t}
          </button>
        ))}
      </div>

      <input
        type="text"
        placeholder="Search by name or code…"
        value={q}
        onChange={(e) => setQ(e.target.value)}
        className="block w-full rounded-lg border border-zinc-300 bg-white px-3 py-1.5 text-sm text-zinc-900 placeholder:text-zinc-400 focus:outline-none focus:ring-2 focus:ring-zinc-900 dark:border-zinc-600 dark:bg-zinc-800 dark:text-white"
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
          isAdmin={isAdmin}
          onEdit={handleEdit}
          onDelete={handleDelete}
        />
      )}
    </div>
  );
}
