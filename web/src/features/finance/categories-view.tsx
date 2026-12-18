"use client";

import { Card, EmptyState, ErrorState, LoadingBlock } from "@/components/ui/states";
import { useLookups } from "./api";
import type { FinanceScope } from "./types";

export function CategoriesView({ scope }: { scope: FinanceScope }) {
  const lookups = useLookups(scope);
  if (lookups.isPending) return <LoadingBlock rows={6} />;
  if (lookups.isError) return <ErrorState error={lookups.error} onRetry={() => lookups.refetch()} />;
  const cats = lookups.data.categories;
  const group = (type: number, title: string) => {
    const roots = cats.filter((c) => c.type === type && !c.parentId);
    return (
      <Card>
        <h2 className="mb-3 font-semibold">{title}</h2>
        {roots.length === 0 ? (
          <EmptyState title="Chưa có danh mục" />
        ) : (
          <ul className="flex flex-col gap-2">
            {roots.map((r) => {
              const kids = cats.filter((c) => c.parentId === r.id);
              return (
                <li key={r.id}>
                  <div className="flex items-center gap-2">
                    <span className="size-2.5 rounded-full" style={{ background: r.color ?? "var(--muted)" }} aria-hidden />
                    <span className="font-medium">{r.name}</span>
                  </div>
                  {kids.length > 0 && (
                    <ul className="ml-5 mt-1 flex flex-wrap gap-1.5">
                      {kids.map((k) => (
                        <li key={k.id} className="rounded-full surface-2 px-2.5 py-0.5 text-sm">
                          {k.name}
                        </li>
                      ))}
                    </ul>
                  )}
                </li>
              );
            })}
          </ul>
        )}
      </Card>
    );
  };
  return (
    <div className="grid gap-4 lg:grid-cols-2">
      {group(1, "Danh mục chi")}
      {group(2, "Danh mục thu")}
    </div>
  );
}
