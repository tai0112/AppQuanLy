"use client";

import { useMemo, useState } from "react";
import { useDebounced, usePageFor } from "@/lib/hooks";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Input, Select } from "@/components/ui/field";
import { Confirm } from "@/components/ui/confirm";
import { Badge, Card, EmptyState, ErrorState, LoadingBlock, Pagination } from "@/components/ui/states";
import { Drawer } from "@/components/ui/drawer";
import { BffError } from "@/lib/bff";
import { formatDateTime } from "@/lib/format";
import { currentPeriodKey, isPeriodKey, periodOf } from "@/lib/period";
import { deleteTransaction, scopeKey, useLookups, useTransactions } from "./api";
import { Money } from "./money";
import { PeriodPicker } from "./period-picker";
import { TransactionForm } from "./transaction-form";
import { TYPE_LABEL, type FinanceScope, type Lookups, type Txn } from "./types";

interface Filters {
  m: string;
  type?: number;
  accountId?: string;
  categoryId?: string;
}

const UUID = /^[0-9a-f-]{36}$/i;

/** Bộ lọc: cá nhân lưu lên URL (chỉ tháng / loại / nguồn tiền / danh mục — KHÔNG lưu từ khoá tìm kiếm); quản trị giữ trong trang. */
function useFilters(urlSync: boolean, startDay: number): [Filters, (f: Partial<Filters>) => void] {
  const sp = useSearchParams();
  const router = useRouter();
  const path = usePathname();
  const fromUrl = (): Filters => {
    const m = sp.get("m");
    const t = Number(sp.get("type"));
    const a = sp.get("account");
    const c = sp.get("category");
    return {
      m: isPeriodKey(m) ? m : currentPeriodKey(startDay),
      type: [1, 2, 3].includes(t) ? t : undefined,
      accountId: a && UUID.test(a) ? a : undefined,
      categoryId: c && UUID.test(c) ? c : undefined,
    };
  };
  const [local, setLocal] = useState<Filters>(() => (urlSync ? fromUrl() : { m: currentPeriodKey(startDay) }));
  const current = urlSync ? fromUrl() : local;
  const set = (f: Partial<Filters>) => {
    const next = { ...current, ...f };
    if (!urlSync) return setLocal(next);
    const q = new URLSearchParams();
    q.set("m", next.m);
    if (next.type) q.set("type", String(next.type));
    if (next.accountId) q.set("account", next.accountId);
    if (next.categoryId) q.set("category", next.categoryId);
    router.replace(`${path}?${q.toString()}`, { scroll: false });
  };
  return [current, set];
}

export function TransactionsView({ scope, urlSync, ownerLabel }: { scope: FinanceScope; urlSync: boolean; ownerLabel?: string }) {
  const lookups = useLookups(scope);
  if (lookups.isPending) return <LoadingBlock rows={6} />;
  if (lookups.isError) return <ErrorState error={lookups.error} onRetry={() => lookups.refetch()} />;
  return <Inner scope={scope} urlSync={urlSync} lookups={lookups.data} ownerLabel={ownerLabel} />;
}

function Inner({ scope, urlSync, lookups, ownerLabel }: { scope: FinanceScope; urlSync: boolean; lookups: Lookups; ownerLabel?: string }) {
  const qc = useQueryClient();
  const [f, setF] = useFilters(urlSync, lookups.settings.monthStartDay);
  const [q, setQ] = useState("");
  const qDebounced = useDebounced(q.trim());
  const [page, setPage] = usePageFor(`${f.m}|${f.type}|${f.accountId}|${f.categoryId}|${qDebounced}`);
  const [editing, setEditing] = useState<Txn | null>(null);
  const [creating, setCreating] = useState(false);
  // Mỗi lần mở form → key mới: form dựng lại với giá trị đúng ngay từ lần render đầu (không reset trễ ghi đè thứ người dùng vừa gõ)
  const [formSeq, setFormSeq] = useState(0);
  const openEdit = (t: Txn) => (setEditing(t), setFormSeq((n) => n + 1));
  const [deleting, setDeleting] = useState<Txn | null>(null);
  const [delBusy, setDelBusy] = useState(false);
  const [delError, setDelError] = useState<string | null>(null);
  const [filtersOpen, setFiltersOpen] = useState(false);

  const period = useMemo(() => periodOf(f.m, lookups.settings.monthStartDay), [f.m, lookups.settings.monthStartDay]);
  const list = useTransactions(scope, { from: period.from, to: period.toExclusive, type: f.type, accountId: f.accountId, categoryId: f.categoryId, q: qDebounced || undefined, page, pageSize: 30 });
  const canWrite = scope.kind === "me" || scope.canEdit;
  const base = lookups.settings.baseCurrency;
  const cats = lookups.categories;

  async function doDelete() {
    if (!deleting) return;
    setDelBusy(true);
    setDelError(null);
    try {
      await deleteTransaction(scope, deleting.id, deleting.version);
      await qc.invalidateQueries({ queryKey: scopeKey(scope) });
      setDeleting(null);
    } catch (e) {
      setDelError(e instanceof BffError ? e.message : "Không xoá được");
      if (e instanceof BffError && e.status === 409) await qc.invalidateQueries({ queryKey: scopeKey(scope) });
    } finally {
      setDelBusy(false);
    }
  }

  const filterControls = (
    <>
      <Select aria-label="Loại" value={f.type ?? ""} onChange={(e) => setF({ type: e.target.value ? Number(e.target.value) : undefined })}>
        <option value="">Tất cả loại</option>
        <option value="1">Chi</option>
        <option value="2">Thu</option>
        <option value="3">Chuyển khoản</option>
      </Select>
      <Select aria-label="Nguồn tiền" value={f.accountId ?? ""} onChange={(e) => setF({ accountId: e.target.value || undefined })}>
        <option value="">Mọi nguồn tiền</option>
        {lookups.accounts.map((a) => (
          <option key={a.id} value={a.id}>
            {a.name}
          </option>
        ))}
      </Select>
      <Select aria-label="Danh mục" value={f.categoryId ?? ""} onChange={(e) => setF({ categoryId: e.target.value || undefined })}>
        <option value="">Mọi danh mục</option>
        {cats
          .filter((c) => !c.parentId)
          .map((c) => (
            <option key={c.id} value={c.id}>
              {c.type === 2 ? "Thu · " : "Chi · "}
              {c.name}
            </option>
          ))}
      </Select>
    </>
  );

  return (
    <div className="flex flex-col gap-4">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <PeriodPicker value={f.m} startDay={lookups.settings.monthStartDay} onChange={(m) => setF({ m })} />
        <div className="flex gap-2">
          <Button variant="secondary" className="md:hidden" onClick={() => setFiltersOpen(true)}>
            Bộ lọc
          </Button>
          {scope.kind === "me" && (
            <Button onClick={() => (setCreating(true), setFormSeq((n) => n + 1))} disabled={!lookups.accounts.length}>
              + Thêm giao dịch
            </Button>
          )}
        </div>
      </div>
      <div className="hidden gap-2 md:grid md:grid-cols-4">
        <Input placeholder="Tìm trong ghi chú…" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Tìm trong ghi chú" />
        {filterControls}
      </div>
      <Input className="md:hidden" placeholder="Tìm trong ghi chú…" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Tìm trong ghi chú" />
      <Drawer open={filtersOpen} onClose={() => setFiltersOpen(false)} title="Bộ lọc">
        <div className="flex flex-col gap-3">{filterControls}</div>
      </Drawer>

      {list.data && (
        <div className="grid grid-cols-2 gap-3 sm:grid-cols-3">
          <Card>
            <p className="text-sm text-muted">Tổng thu (theo bộ lọc)</p>
            <Money value={list.data.income} code={base} currencies={lookups.currencies} tone="income" className="block text-left text-xl font-semibold" />
          </Card>
          <Card>
            <p className="text-sm text-muted">Tổng chi (theo bộ lọc)</p>
            <Money value={list.data.expense} code={base} currencies={lookups.currencies} tone="expense" className="block text-left text-xl font-semibold" />
          </Card>
          <Card className="col-span-2 sm:col-span-1">
            <p className="text-sm text-muted">Số giao dịch</p>
            <p className="text-xl font-semibold">{list.data.totalCount}</p>
          </Card>
        </div>
      )}
      {list.data?.missingRateCurrencies.length ? (
        <p className="text-sm text-amber-600">Thiếu tỷ giá {list.data.missingRateCurrencies.join(", ")} → cộng theo số gốc như ứng dụng.</p>
      ) : null}

      <Card className="p-0 sm:p-0">
        {list.isPending ? (
          <div className="p-4">
            <LoadingBlock rows={6} />
          </div>
        ) : list.isError ? (
          <div className="p-4">
            <ErrorState error={list.error} onRetry={() => list.refetch()} />
          </div>
        ) : list.data.items.length === 0 ? (
          <div className="p-4">
            <EmptyState title="Không có giao dịch trong phạm vi lọc">Dữ liệu chỉ có trên điện thoại hoặc chưa đồng bộ sẽ chưa xuất hiện ở đây.</EmptyState>
          </div>
        ) : (
          <>
            <table className="hidden w-full text-sm md:table">
              <thead className="surface-2 text-left">
                <tr>
                  <th className="px-4 py-2.5 font-medium">Thời điểm</th>
                  <th className="px-4 py-2.5 font-medium">Danh mục</th>
                  <th className="px-4 py-2.5 font-medium">Nguồn tiền</th>
                  <th className="px-4 py-2.5 font-medium">Ghi chú</th>
                  <th className="px-4 py-2.5 text-right font-medium">Số tiền</th>
                  {canWrite && <th className="px-4 py-2.5" aria-label="Thao tác" />}
                </tr>
              </thead>
              <tbody className={list.isFetching ? "opacity-70 transition-opacity" : "transition-opacity"}>
                {list.data.items.map((t) => (
                  <tr key={t.id} className="anim-fade border-t border-soft hover:bg-black/[0.02] dark:hover:bg-white/[0.03]">
                    <td className="whitespace-nowrap px-4 py-2.5">{formatDateTime(t.occurredAt)}</td>
                    <td className="px-4 py-2.5">
                      {t.type === 3 ? <Badge tone="blue">Chuyển khoản</Badge> : t.categoryName ?? <span className="text-muted">—</span>}
                    </td>
                    <td className="px-4 py-2.5">
                      {t.accountName}
                      {t.toAccountName ? ` → ${t.toAccountName}` : ""}
                    </td>
                    <td className="max-w-[260px] truncate px-4 py-2.5 text-muted" title={t.note ?? ""}>
                      {t.note}
                    </td>
                    <td className="px-4 py-2.5">
                      <Money value={(t.type === 1 ? "-" : t.type === 2 ? "+" : "") + t.amount} code={t.currencyCode} currencies={lookups.currencies} tone={t.type === 1 ? "expense" : t.type === 2 ? "income" : undefined} className="block" />
                    </td>
                    {canWrite && (
                      <td className="whitespace-nowrap px-4 py-2.5 text-right">
                        <RowActions t={t} scope={scope} onEdit={() => openEdit(t)} onDelete={() => setDeleting(t)} />
                      </td>
                    )}
                  </tr>
                ))}
              </tbody>
            </table>
            <ul className="divide-y divide-[var(--border)] md:hidden">
              {list.data.items.map((t) => (
                <li key={t.id} className="anim-fade flex items-start justify-between gap-3 px-4 py-3">
                  <div className="min-w-0">
                    <p className="font-medium">{t.type === 3 ? "Chuyển khoản" : t.categoryName ?? "—"}</p>
                    <p className="text-xs text-muted">
                      {formatDateTime(t.occurredAt)} · {t.accountName}
                    </p>
                    {t.note && <p className="truncate text-sm text-muted">{t.note}</p>}
                    {canWrite && (
                      <div className="mt-1">
                        <RowActions t={t} scope={scope} onEdit={() => openEdit(t)} onDelete={() => setDeleting(t)} />
                      </div>
                    )}
                  </div>
                  <Money value={(t.type === 1 ? "-" : t.type === 2 ? "+" : "") + t.amount} code={t.currencyCode} currencies={lookups.currencies} tone={t.type === 1 ? "expense" : t.type === 2 ? "income" : undefined} className="font-semibold" />
                </li>
              ))}
            </ul>
            <div className="px-4 pb-3">
              <Pagination page={list.data.page} pageSize={list.data.pageSize} total={list.data.totalCount} onPage={setPage} />
            </div>
          </>
        )}
      </Card>

      <TransactionForm key={formSeq} scope={scope} lookups={lookups} open={creating || !!editing} initial={editing} ownerLabel={ownerLabel} onClose={() => (setCreating(false), setEditing(null))} />
      <Confirm
        open={!!deleting}
        title="Xoá giao dịch?"
        confirmLabel="Xoá"
        danger
        busy={delBusy}
        onConfirm={doDelete}
        onClose={() => (setDeleting(null), setDelError(null))}
      >
        {deleting && (
          <>
            <p>
              {TYPE_LABEL[deleting.type]} <Money value={deleting.amount} code={deleting.currencyCode} currencies={lookups.currencies} /> · {deleting.categoryName} · {formatDateTime(deleting.occurredAt)}
            </p>
            <p className="text-muted">Giao dịch được xoá mềm và đồng bộ xoá trên điện thoại ở lần đồng bộ tới.</p>
            {delError && (
              <p role="alert" className="text-expense">
                {delError}
              </p>
            )}
          </>
        )}
      </Confirm>
    </div>
  );
}

function RowActions({ t, scope, onEdit, onDelete }: { t: Txn; scope: FinanceScope; onEdit: () => void; onDelete: () => void }) {
  if (!t.editable) return <span className="text-xs text-muted" title={t.lockedReason ?? ""}>🔒 {t.lockedReason?.split(" — ")[0]}</span>;
  return (
    <span className="inline-flex gap-1">
      <Button variant="ghost" size="sm" onClick={onEdit} aria-label="Sửa giao dịch">
        Sửa
      </Button>
      {scope.kind === "me" && (
        <Button variant="ghost" size="sm" onClick={onDelete} aria-label="Xoá giao dịch">
          Xoá
        </Button>
      )}
    </span>
  );
}
