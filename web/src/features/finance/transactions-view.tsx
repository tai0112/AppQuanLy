"use client";

import { useMemo, useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { useDebounced, usePageFor } from "@/lib/hooks";
import { Button } from "@/components/ui/button";
import { Input, Select, Textarea } from "@/components/ui/field";
import { Confirm } from "@/components/ui/confirm";
import { Badge, Card, EmptyState, ErrorState, LoadingBlock, Pagination, Skeleton } from "@/components/ui/states";
import { Drawer } from "@/components/ui/drawer";
import { BffError } from "@/lib/bff";
import { formatDateTime } from "@/lib/format";
import { ALL_TIME, filtersKey, isFiltered, resolvePeriod, type TxnFilters } from "@/lib/txn-filters";
import { canViewImages, deleteTransaction, scopeKey, useLookups, useTransactions } from "./api";
import { Money } from "./money";
import { PeriodFilter } from "./period-picker";
import { TransactionForm } from "./transaction-form";
import { TransactionDetail } from "./transaction-detail";
import { canCreateIn, canDeleteIn, canEditIn, TYPE_LABEL, type FinanceScope, type Lookups, type Txn } from "./types";
import { IconImage } from "@/components/shell/icons";

const PAGE_SIZE = 30;

/**
 * Lịch sử thu chi dùng chung (cá nhân + quản trị). Bộ lọc do nơi dùng giữ (cá nhân: URL; quản trị: trang dữ liệu người dùng)
 * để quay lại từ biểu đồ / tab khác vẫn đúng ngữ cảnh. Tổng thu / chi / chênh lệch / số giao dịch tính trên TOÀN BỘ kết quả lọc (máy chủ).
 */
export function TransactionsView(props: { scope: FinanceScope; filters: TxnFilters; onFilters: (f: TxnFilters) => void; ownerLabel?: string }) {
  const lookups = useLookups(props.scope);
  if (lookups.isPending) return <LoadingBlock rows={6} />;
  if (lookups.isError) return <ErrorState error={lookups.error} onRetry={() => lookups.refetch()} />;
  return <Inner {...props} lookups={lookups.data} />;
}

const sign = (t: Txn, accountId?: string) =>
  t.type === 1 ? "-" : t.type === 2 ? "+" : accountId ? (t.toAccountId === accountId ? "+" : t.accountId === accountId ? "-" : "") : "";

function Inner({
  scope,
  filters: f,
  onFilters,
  ownerLabel,
  lookups,
}: {
  scope: FinanceScope;
  filters: TxnFilters;
  onFilters: (f: TxnFilters) => void;
  ownerLabel?: string;
  lookups: Lookups;
}) {
  const qc = useQueryClient();
  const [q, setQ] = useState("");
  const qDebounced = useDebounced(q.trim());
  const [page, setPage] = usePageFor(`${filtersKey(f)}|${qDebounced}`);
  const [detail, setDetail] = useState<Txn | null>(null);
  const [editing, setEditing] = useState<Txn | null>(null);
  const [creating, setCreating] = useState(false);
  // Mỗi lần mở form → key mới: form dựng lại với giá trị đúng ngay từ lần render đầu
  const [formSeq, setFormSeq] = useState(0);
  const [deleting, setDeleting] = useState<Txn | null>(null);
  const [delReason, setDelReason] = useState("");
  const [delBusy, setDelBusy] = useState(false);
  const [delError, setDelError] = useState<string | null>(null);
  const [filtersOpen, setFiltersOpen] = useState(false);
  const set = (p: Partial<TxnFilters>) => onFilters({ ...f, ...p });
  const admin = scope.kind === "admin";
  const images = canViewImages(scope);

  const range = useMemo(() => resolvePeriod(f.period, lookups.settings.monthStartDay), [f.period, lookups.settings.monthStartDay]);
  const list = useTransactions(scope, {
    from: range.from,
    to: range.to,
    allTime: range.allTime,
    type: f.type,
    accountId: f.accountId,
    categoryId: f.categoryId,
    categoryGroup: f.group,
    hasImages: images && f.hasImages ? true : undefined,
    q: qDebounced || undefined,
    page,
    pageSize: PAGE_SIZE,
  });
  const base = lookups.settings.baseCurrency;
  const cats = lookups.categories;
  const rowActions = canEditIn(scope) || canDeleteIn(scope);

  const openEdit = (t: Txn) => (setDetail(null), setEditing(t), setFormSeq((n) => n + 1));
  const openDelete = (t: Txn) => (setDetail(null), setDeleting(t), setDelReason(""), setDelError(null));

  async function doDelete() {
    if (!deleting) return;
    if (admin && delReason.trim().length < 5) return setDelError("Nhập lý do xoá (tối thiểu 5 ký tự)");
    setDelBusy(true);
    setDelError(null);
    try {
      await deleteTransaction(scope, deleting.id, deleting.version, admin ? delReason.trim() : undefined);
      await qc.invalidateQueries({ queryKey: scopeKey(scope) });
      setDeleting(null);
    } catch (e) {
      setDelError(e instanceof BffError ? e.message : "Không xoá được");
      if (e instanceof BffError && e.status === 409) await qc.invalidateQueries({ queryKey: scopeKey(scope) });
    } finally {
      setDelBusy(false);
    }
  }

  const catValue = f.group ? `group:${f.group}` : (f.categoryId ?? "");
  const accountName = f.accountId ? lookups.accounts.find((a) => a.id === f.accountId)?.name : undefined;

  const filterControls = (
    <>
      <Select aria-label="Loại" value={f.type ?? ""} onChange={(e) => set({ type: e.target.value ? Number(e.target.value) : undefined })}>
        <option value="">Thu, chi & chuyển khoản</option>
        <option value="1">Chỉ chi</option>
        <option value="2">Chỉ thu</option>
        <option value="3">Chuyển khoản</option>
      </Select>
      <Select aria-label="Nguồn tiền" value={f.accountId ?? ""} onChange={(e) => set({ accountId: e.target.value || undefined })}>
        <option value="">Mọi nguồn tiền</option>
        {lookups.accounts.map((a) => (
          <option key={a.id} value={a.id}>
            {a.name}
            {a.isArchived ? " (đã lưu trữ)" : ""}
          </option>
        ))}
      </Select>
      <Select
        aria-label="Danh mục"
        value={catValue}
        onChange={(e) => {
          const v = e.target.value;
          if (v.startsWith("group:"))
            set({
              group: v.slice(6) as TxnFilters["group"],
              categoryId: undefined,
            });
          else set({ categoryId: v || undefined, group: undefined });
        }}
      >
        <option value="">Mọi danh mục</option>
        {cats
          .filter((c) => !c.parentId)
          .map((c) => (
            <option key={c.id} value={c.id}>
              {c.type === 2 ? "Thu · " : "Chi · "}
              {c.name}
            </option>
          ))}
        <option value="group:uncategorized">Chi · Chưa phân loại</option>
        {f.group === "other" && <option value="group:other">Chi · Khác (ngoài các nhóm lớn của kỳ)</option>}
      </Select>
      {images && (
        <label className="flex min-h-10 items-center gap-2 rounded-xl border border-soft px-3 text-sm">
          <input type="checkbox" checked={!!f.hasImages} onChange={(e) => set({ hasImages: e.target.checked || undefined })} />
          Chỉ giao dịch có ảnh
        </label>
      )}
    </>
  );

  const d = list.data;
  return (
    <div className="flex flex-col gap-4">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <PeriodFilter value={f.period} startDay={lookups.settings.monthStartDay} onChange={(period) => set({ period })} />
        <div className="flex gap-2">
          <Button variant="secondary" className="md:hidden" onClick={() => setFiltersOpen(true)}>
            Bộ lọc
          </Button>
          {canCreateIn(scope) && (
            <Button onClick={() => (setCreating(true), setFormSeq((n) => n + 1))} disabled={!lookups.accounts.length}>
              + Thêm thu / chi
            </Button>
          )}
        </div>
      </div>
      <div className={`hidden gap-2 md:grid ${images ? "md:grid-cols-5" : "md:grid-cols-4"}`}>
        <Input placeholder="Tìm trong ghi chú…" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Tìm trong ghi chú" />
        {filterControls}
      </div>
      <Input className="md:hidden" placeholder="Tìm trong ghi chú…" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Tìm trong ghi chú" />
      <Drawer open={filtersOpen} onClose={() => setFiltersOpen(false)} title="Bộ lọc">
        <div className="flex flex-col gap-3">{filterControls}</div>
      </Drawer>

      {(isFiltered(f) || q) && (
        <div className="flex flex-wrap items-center gap-2 text-sm" aria-label="Bộ lọc đang áp dụng">
          <span className="text-muted">Đang xem:</span>
          <Badge tone="blue">{range.label}</Badge>
          {f.type && <Badge>{f.type === 1 ? "Chi" : f.type === 2 ? "Thu" : "Chuyển khoản"}</Badge>}
          {accountName && <Badge>Nguồn: {accountName}</Badge>}
          {f.categoryId && <Badge>Danh mục: {cats.find((c) => c.id === f.categoryId)?.name ?? "?"}</Badge>}
          {f.group && <Badge>{f.group === "other" ? "Nhóm Khác" : "Chưa phân loại"}</Badge>}
          {f.hasImages && <Badge>Có ảnh</Badge>}
          <Button variant="ghost" size="sm" onClick={() => (onFilters(ALL_TIME), setQ(""))}>
            ✕ Xoá lọc (toàn bộ lịch sử)
          </Button>
        </div>
      )}

      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4" aria-live="polite">
        <SumCard label="Số giao dịch" loading={!d}>
          <p className="text-xl font-semibold tabular-nums">{d?.totalCount.toLocaleString("vi-VN")}</p>
        </SumCard>
        <SumCard label="Tổng thu" loading={!d}>
          <Money
            value={d?.income}
            code={base}
            currencies={lookups.currencies}
            tone="income"
            sign
            className="block text-left text-lg font-semibold [overflow-wrap:anywhere] sm:text-xl"
          />
        </SumCard>
        <SumCard label="Tổng chi" loading={!d}>
          <Money
            value={d ? (d.expense === "0" ? "0" : `-${d.expense}`) : undefined}
            code={base}
            currencies={lookups.currencies}
            tone="expense"
            className="block text-left text-lg font-semibold [overflow-wrap:anywhere] sm:text-xl"
          />
        </SumCard>
        <SumCard label="Chênh lệch" loading={!d}>
          <Money
            value={d?.net}
            code={base}
            currencies={lookups.currencies}
            tone="auto"
            sign
            className="block text-left text-lg font-semibold [overflow-wrap:anywhere] sm:text-xl"
          />
        </SumCard>
      </div>
      {d?.missingRateCurrencies.length ? <p className="text-sm text-amber-600">Thiếu tỷ giá {d.missingRateCurrencies.join(", ")} → cộng theo số gốc như ứng dụng.</p> : null}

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
            <EmptyState title={isFiltered(f) || q ? "Không có giao dịch khớp bộ lọc" : "Chưa có giao dịch nào"}>
              {isFiltered(f) || q ? (
                <Button variant="secondary" size="sm" onClick={() => (onFilters(ALL_TIME), setQ(""))}>
                  Xem toàn bộ lịch sử
                </Button>
              ) : (
                "Dữ liệu chỉ có trên điện thoại hoặc chưa đồng bộ sẽ chưa xuất hiện ở đây."
              )}
            </EmptyState>
          </div>
        ) : (
          <>
            <div className="hidden overflow-x-auto lg:block">
              <table className="w-full text-sm">
                <thead className="surface-2 text-left">
                  <tr>
                    <th className="px-4 py-2.5 font-medium">Ngày</th>
                    <th className="px-4 py-2.5 font-medium">Danh mục</th>
                    <th className="px-4 py-2.5 font-medium">Ghi chú</th>
                    <th className="px-4 py-2.5 font-medium">Nguồn tiền</th>
                    {images && <th className="px-2 py-2.5 text-center font-medium">Ảnh</th>}
                    <th className="px-4 py-2.5 text-right font-medium">Số tiền</th>
                    {rowActions && <th className="px-4 py-2.5" aria-label="Thao tác" />}
                  </tr>
                </thead>
                <tbody className={list.isFetching ? "opacity-70 transition-opacity" : "transition-opacity"}>
                  {list.data.items.map((t) => (
                    <tr key={t.id} className="cursor-pointer border-t border-soft hover:bg-black/[0.03] dark:hover:bg-white/[0.04]" onClick={() => setDetail(t)}>
                      <td className="whitespace-nowrap px-4 py-2.5">
                        <button
                          type="button"
                          className="text-left underline-offset-2 hover:underline"
                          onClick={(e) => (e.stopPropagation(), setDetail(t))}
                          aria-label={`Xem chi tiết giao dịch ${formatDateTime(t.occurredAt)}`}
                        >
                          {formatDateTime(t.occurredAt)}
                        </button>
                      </td>
                      <td className="px-4 py-2.5">
                        {t.type === 3 ? <Badge tone="blue">Chuyển khoản</Badge> : (t.categoryName ?? <span className="text-muted">Chưa phân loại</span>)}
                      </td>
                      <td className="max-w-[240px] truncate px-4 py-2.5 text-muted" title={t.note ?? ""}>
                        {t.note}
                      </td>
                      <td className="px-4 py-2.5">
                        {t.accountName}
                        {t.toAccountName ? ` → ${t.toAccountName}` : ""}
                      </td>
                      {images && <td className="px-2 py-2.5 text-center">{t.imageCount ? <ImageCount n={t.imageCount} /> : null}</td>}
                      <td className="px-4 py-2.5">
                        <Money
                          value={sign(t, f.accountId) + t.amount}
                          code={t.currencyCode}
                          currencies={lookups.currencies}
                          tone={t.type === 1 ? "expense" : t.type === 2 ? "income" : undefined}
                          className="block font-medium"
                        />
                      </td>
                      {rowActions && (
                        <td className="whitespace-nowrap px-4 py-2.5 text-right" onClick={(e) => e.stopPropagation()}>
                          <RowActions t={t} scope={scope} onEdit={() => openEdit(t)} onDelete={() => openDelete(t)} />
                        </td>
                      )}
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <ul className="divide-y divide-[var(--border)] lg:hidden">
              {list.data.items.map((t) => (
                <li key={t.id}>
                  <button type="button" className="flex min-h-14 w-full items-start justify-between gap-3 px-4 py-3 text-left" onClick={() => setDetail(t)}>
                    <span className="min-w-0">
                      <span className="block font-medium">
                        {t.type === 3 ? "Chuyển khoản" : (t.categoryName ?? "Chưa phân loại")} {t.imageCount ? <ImageCount n={t.imageCount} /> : null}
                      </span>
                      <span className="block text-xs text-muted">
                        {formatDateTime(t.occurredAt)} · {t.accountName}
                        {t.toAccountName ? ` → ${t.toAccountName}` : ""}
                      </span>
                      {t.note && <span className="block truncate text-sm text-muted">{t.note}</span>}
                    </span>
                    <Money
                      value={sign(t, f.accountId) + t.amount}
                      code={t.currencyCode}
                      currencies={lookups.currencies}
                      tone={t.type === 1 ? "expense" : t.type === 2 ? "income" : undefined}
                      className="font-semibold"
                    />
                  </button>
                </li>
              ))}
            </ul>
            <div className="px-4 pb-3">
              <Pagination page={list.data.page} pageSize={list.data.pageSize} total={list.data.totalCount} onPage={setPage} />
            </div>
          </>
        )}
      </Card>

      <TransactionDetail scope={scope} lookups={lookups} txn={detail} ownerLabel={ownerLabel} onClose={() => setDetail(null)} onEdit={openEdit} onDelete={openDelete} />
      <TransactionForm
        key={formSeq}
        scope={scope}
        lookups={lookups}
        open={creating || !!editing}
        initial={editing}
        ownerLabel={ownerLabel}
        onClose={() => (setCreating(false), setEditing(null))}
      />
      <Confirm
        open={!!deleting}
        title={admin ? "Xoá giao dịch của người dùng?" : "Xoá giao dịch?"}
        confirmLabel="Xoá"
        danger
        busy={delBusy}
        onConfirm={doDelete}
        onClose={() => (setDeleting(null), setDelError(null))}
      >
        {deleting && (
          <>
            <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1">
              {admin && (
                <>
                  <dt className="text-muted">Người dùng</dt>
                  <dd className="font-medium">{ownerLabel}</dd>
                </>
              )}
              <dt className="text-muted">Loại</dt>
              <dd>{TYPE_LABEL[deleting.type]}</dd>
              <dt className="text-muted">Số tiền</dt>
              <dd>
                <Money value={deleting.amount} code={deleting.currencyCode} currencies={lookups.currencies} className="font-semibold" />
              </dd>
              <dt className="text-muted">Ngày</dt>
              <dd>{formatDateTime(deleting.occurredAt)}</dd>
              <dt className="text-muted">Danh mục</dt>
              <dd>{deleting.categoryName ?? "—"}</dd>
            </dl>
            <p className="text-muted">Giao dịch được xoá mềm (ảnh đính kèm được giữ lại trên máy chủ) và đồng bộ xoá trên điện thoại ở lần đồng bộ tới.</p>
            {admin && (
              <label className="flex flex-col gap-1">
                <span className="font-medium">Lý do xoá (bắt buộc, ghi nhật ký)</span>
                <Textarea rows={2} value={delReason} onChange={(e) => setDelReason(e.target.value)} maxLength={500} />
              </label>
            )}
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

function SumCard({ label, loading, children }: { label: string; loading: boolean; children: React.ReactNode }) {
  return (
    <section className="surface rounded-2xl p-4">
      <p className="text-sm text-muted">{label}</p>
      {loading ? <Skeleton className="mt-2 h-7 w-28" /> : <div className="mt-1 min-w-0 break-words">{children}</div>}
    </section>
  );
}

function ImageCount({ n }: { n: number }) {
  return (
    <span className="inline-flex items-center gap-1 rounded-full surface-2 px-1.5 py-0.5 align-middle text-xs text-muted" title={`${n} ảnh`} aria-label={`${n} ảnh`}>
      <IconImage className="size-3.5" />
      {n}
    </span>
  );
}

function RowActions({ t, scope, onEdit, onDelete }: { t: Txn; scope: FinanceScope; onEdit: () => void; onDelete: () => void }) {
  if (!t.editable)
    return (
      <span className="text-xs text-muted" title={t.lockedReason ?? ""}>
        🔒 {t.lockedReason?.split(" — ")[0]}
      </span>
    );
  return (
    <span className="inline-flex gap-1">
      {canEditIn(scope) && (
        <Button variant="ghost" size="sm" onClick={onEdit} aria-label="Sửa giao dịch">
          Sửa
        </Button>
      )}
      {canDeleteIn(scope) && (
        <Button variant="ghost" size="sm" onClick={onDelete} aria-label="Xoá giao dịch">
          Xoá
        </Button>
      )}
    </span>
  );
}
