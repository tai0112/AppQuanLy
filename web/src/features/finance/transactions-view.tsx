"use client";

import { useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { useDebounced, usePageFor } from "@/lib/hooks";
import { Button } from "@/components/ui/button";
import { Input, Select, Textarea } from "@/components/ui/field";
import { Confirm } from "@/components/ui/confirm";
import { EmptyState, ErrorState, LoadingBlock, Pagination } from "@/components/ui/states";
import { Drawer } from "@/components/ui/drawer";
import { BffError } from "@/lib/bff";
import { currencyInfo, formatDateTime, formatMoney } from "@/lib/format";
import { toCsv, downloadCsv } from "@/lib/csv";
import { Icon } from "@/components/shell/icons";
import { useMask } from "@/components/shell/shell";
import { ALL_TIME, filtersKey, isFiltered, resolvePeriod, type TxnFilters } from "@/lib/txn-filters";
import { canViewImages, deleteTransaction, fetchTransactionsPage, scopeKey, useLookups, useTransactions } from "./api";
import { Money } from "./money";
import { PeriodFilter } from "./period-picker";
import { TransactionForm } from "./transaction-form";
import { TransactionDetail } from "./transaction-detail";
import { canCreateIn, TYPE_LABEL, type FinanceScope, type Lookups, type Txn } from "./types";
import { FinanceHeader } from "./finance-header";
import { TxnRow } from "./overview-view";
import { MASK, Panel } from "./visual";

const PAGE_SIZE = 30;

/**
 * Lịch sử thu chi dùng chung (cá nhân + quản trị). Bộ lọc do nơi dùng giữ (cá nhân: URL; quản trị: trang dữ liệu người dùng)
 * để quay lại từ biểu đồ / tab khác vẫn đúng ngữ cảnh. Tổng thu / chi / chênh lệch / số giao dịch tính trên TOÀN BỘ kết quả lọc (máy chủ).
 */
export interface TransactionsProps {
  scope: FinanceScope;
  filters: TxnFilters;
  onFilters: (f: TxnFilters) => void;
  ownerLabel?: string;
  /** Tiêu đề trang (cá nhân); không có → hàng công cụ gọn trong trang quản trị. */
  title?: string;
  subtitle?: ReactNode;
  /** Danh sách mở từ biểu đồ / thẻ: nút Quay lại khôi phục chủ, kỳ, tab và vị trí cuộn. */
  onBack?: () => void;
  backLabel?: string;
  /** Mở từ nút tìm kiếm trên thanh trên: đặt con trỏ vào ô tìm. */
  autoFocusSearch?: boolean;
}

export function TransactionsView(props: TransactionsProps) {
  const lookups = useLookups(props.scope);
  if (lookups.isPending) return <LoadingBlock rows={6} />;
  if (lookups.isError) return <ErrorState error={lookups.error} onRetry={() => lookups.refetch()} />;
  return <Inner {...props} lookups={lookups.data} />;
}

const CSV_PAGE = 100;

function Inner({ scope, filters: f, onFilters, ownerLabel, lookups, title, subtitle, onBack, backLabel, autoFocusSearch }: TransactionsProps & { lookups: Lookups }) {
  const [hidden] = useMask();
  const searchRef = useRef<HTMLInputElement>(null);
  useEffect(() => {
    if (autoFocusSearch) searchRef.current?.focus();
  }, [autoFocusSearch]);
  const [csvBusy, setCsvBusy] = useState(false);
  const [csvError, setCsvError] = useState<string | null>(null);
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
  // Đổi bộ lọc thủ công → không còn là "danh sách của một hạn mức" (bỏ cách tính tổng theo hạn mức)
  const set = (p: Partial<TxnFilters>) => onFilters({ ...f, budget: undefined, ...p });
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
    excludeTransfers: f.noTransfers,
    q: qDebounced || undefined,
    page,
    pageSize: PAGE_SIZE,
  });
  const base = lookups.settings.baseCurrency;
  const cats = lookups.categories;
  const cur = currencyInfo(base, lookups.currencies);

  /** Xuất CSV (chỉ dữ liệu của chính mình): đúng bộ lọc + từ khoá, đi qua TOÀN BỘ các trang. */
  async function exportCsv() {
    setCsvBusy(true);
    setCsvError(null);
    try {
      const filter = {
        from: range.from,
        to: range.to,
        allTime: range.allTime,
        type: f.type,
        accountId: f.accountId,
        categoryId: f.categoryId,
        categoryGroup: f.group,
        hasImages: images && f.hasImages ? true : undefined,
        excludeTransfers: f.noTransfers,
        q: qDebounced || undefined,
      };
      const rows: Txn[] = [];
      for (let p = 1; p <= 1000; p++) {
        const res = await fetchTransactionsPage(scope, { ...filter, page: p, pageSize: CSV_PAGE });
        rows.push(...res.items);
        if (res.items.length < CSV_PAGE || rows.length >= res.totalCount) break;
      }
      const body = rows.map((t) => [
        formatDateTime(t.occurredAt),
        TYPE_LABEL[t.type] ?? t.type,
        t.amount,
        t.currencyCode,
        t.type === 3 ? "" : (t.categoryName ?? "Chưa phân loại"),
        t.accountName ?? "",
        t.toAccountName ?? "",
        t.note ?? "",
      ]);
      const stamp = range.allTime ? "TatCa" : range.label.replace(/[^0-9A-Za-z]+/g, "-").replace(/^-|-$/g, "");
      downloadCsv(`LinTin_GiaoDich_${stamp || "Loc"}.csv`, toCsv([["Thời gian", "Loại", "Số tiền", "Tiền tệ", "Danh mục", "Nguồn tiền", "Đến nguồn", "Ghi chú"], ...body]));
    } catch (e) {
      setCsvError(e instanceof BffError ? e.message : "Không xuất được CSV");
    } finally {
      setCsvBusy(false);
    }
  }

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

  const sel = "v4-select md:w-auto md:max-w-[230px]";
  const filterControls = (
    <>
      <Select className={sel} aria-label="Loại" value={f.type ?? ""} onChange={(e) => set({ type: e.target.value ? Number(e.target.value) : undefined })}>
        <option value="">Thu, chi & chuyển khoản</option>
        <option value="1">Chỉ chi</option>
        <option value="2">Chỉ thu</option>
        <option value="3">Chuyển khoản</option>
      </Select>
      <Select className={sel} aria-label="Nguồn tiền" value={f.accountId ?? ""} onChange={(e) => set({ accountId: e.target.value || undefined })}>
        <option value="">Mọi nguồn tiền</option>
        {lookups.accounts.map((a) => (
          <option key={a.id} value={a.id}>
            {a.name}
            {a.isArchived ? " (đã lưu trữ)" : ""}
          </option>
        ))}
      </Select>
      <Select
        className={sel}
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
          .flatMap((c) => [c, ...cats.filter((k) => k.parentId === c.id)])
          .map((c) => (
            <option key={c.id} value={c.id}>
              {c.parentId ? "\u00a0\u00a0\u00a0↳ " : c.type === 2 ? "Thu · " : "Chi · "}
              {c.name}
            </option>
          ))}
        <option value="group:uncategorized">Chi · Chưa phân loại</option>
        {f.group === "other" && <option value="group:other">Chi · Khác (ngoài các nhóm lớn của kỳ)</option>}
      </Select>
      {images && (
        <label className="flex min-h-[42px] items-center gap-2 rounded-[11px] border border-soft bg-[var(--surface)] px-3 text-sm">
          <input type="checkbox" className="size-[17px] accent-[var(--brand-600)]" checked={!!f.hasImages} onChange={(e) => set({ hasImages: e.target.checked || undefined })} />
          Có ảnh
        </label>
      )}
    </>
  );

  const d = list.data;
  const chips = [
    range.label,
    f.type ? (f.type === 1 ? "Chi" : f.type === 2 ? "Thu" : "Chuyển khoản") : null,
    f.noTransfers && !f.type ? "Thu & chi (không gồm chuyển khoản)" : null,
    accountName ? `Nguồn: ${accountName}` : null,
    f.categoryId ? `Danh mục: ${cats.find((c) => c.id === f.categoryId)?.name ?? "?"}` : null,
    f.group ? (f.group === "other" ? "Nhóm Khác" : "Chưa phân loại") : null,
    f.hasImages ? "Có ảnh" : null,
    f.budget ? "Khoản chi tính vào hạn mức" : null,
    q ? `“${q}”` : null,
  ].filter(Boolean) as string[];
  const amt = (v?: string) => (v === undefined ? "…" : hidden ? MASK : formatMoney(v, cur));
  // Mở từ định mức: tổng Chi theo quy tắc hạn mức (chỉ phần quy đổi được) → khớp "Đã chi" của thẻ ngân sách
  const budgetTotals = !!f.budget && d?.expenseConverted != null;
  const missingIds = new Set(d?.missingRateIds ?? []);
  return (
    <div>
      <FinanceHeader
        title={title}
        subtitle={subtitle}
        onSearch={() => searchRef.current?.focus()}
        onAdd={canCreateIn(scope) ? () => (setCreating(true), setFormSeq((n) => n + 1)) : undefined}
        addDisabled={!lookups.accounts.length}
      />
      <Panel
        title="Lịch sử thu chi"
        action={
          <div className="flex flex-wrap items-center gap-2">
            {onBack && (
              <button type="button" className="v4-btn" onClick={onBack} data-testid="list-back">
                <Icon name="left" />
                {backLabel ? `Quay lại ${backLabel}` : "Quay lại"}
              </button>
            )}
            {scope.kind === "me" && !hidden && (
              <button type="button" className="v4-btn" onClick={exportCsv} disabled={csvBusy || !d?.totalCount} aria-busy={csvBusy || undefined} data-testid="export-csv">
                <Icon name="download" />
                {csvBusy ? "Đang xuất…" : "CSV"}
              </button>
            )}
          </div>
        }
      >
        <div className="mt-[18px] flex flex-wrap items-center gap-2">
          <Input ref={searchRef} className="v4-select min-w-[170px] flex-1" placeholder="Tìm trong ghi chú…" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Tìm trong ghi chú" />
          <PeriodFilter value={f.period} startDay={lookups.settings.monthStartDay} onChange={(period) => set({ period })} />
          <div className="hidden flex-wrap items-center gap-2 md:flex">{filterControls}</div>
          {/* .v4-btn (ngoài layer) thắng tiện ích md:hidden → ẩn bằng phần tử bọc */}
          <span className="md:hidden">
            <button type="button" className="v4-btn" onClick={() => setFiltersOpen(true)}>
              Bộ lọc
            </button>
          </span>
          {(isFiltered(f) || q) && (
            <button type="button" className="v4-link" onClick={() => (onFilters(ALL_TIME), setQ(""))}>
              <Icon name="close" size={16} />
              Xóa lọc
            </button>
          )}
        </div>
        <Drawer open={filtersOpen} onClose={() => setFiltersOpen(false)} title="Bộ lọc">
          <div className="flex flex-col gap-3">{filterControls}</div>
        </Drawer>
        {csvError && (
          <p role="alert" className="mt-2 text-sm text-expense">
            {csvError}
          </p>
        )}

        <div className="mt-[18px] flex flex-wrap gap-1.5 text-xs" aria-label="Bộ lọc đang áp dụng" data-testid="active-filters">
          {chips.map((c) => (
            <span key={c} className="tag-soft rounded-lg px-2 py-1 font-semibold">
              {c}
            </span>
          ))}
        </div>
        <div className="v4-banner mt-3" aria-live="polite" data-testid="list-totals">
          <b data-testid="list-count">{d ? `${d.totalCount.toLocaleString("vi-VN")} giao dịch` : "…"}</b>
          <b className="text-income" data-testid="list-income">
            Thu {amt(d?.income)}
          </b>
          <b className="text-expense" data-testid="list-expense">
            {budgetTotals ? `Chi tính vào hạn mức ${amt(d?.expenseConverted ?? undefined)}` : `Chi ${amt(d?.expense)}`}
          </b>
          <b data-testid="list-net">{d && Number(d.net) < 0 ? `Chi vượt thu ${hidden ? MASK : formatMoney(d.net.replace(/^-/, ""), cur)}` : `Còn lại ${amt(d?.net)}`}</b>
        </div>
        {d?.missingRateCurrencies.length ? (
          <p className="mt-2 text-sm text-amber-700 dark:text-amber-300" data-testid="list-missing-fx">
            {d.missingRateCount ? `${d.missingRateCount.toLocaleString("vi-VN")} khoản ` : ""}thiếu tỷ giá {d.missingRateCurrencies.join(", ")} (gắn nhãn “Thiếu tỷ giá”) →{" "}
            {budgetTotals
              ? `không cộng vào tổng Chi ở trên, giống “Đã chi” của hạn mức (tính cả theo số gốc: ${amt(d.expense)}).`
              : d.expenseConverted != null && f.type !== 2
                ? `Thu / Chi ở trên cộng theo số gốc như ứng dụng; nếu bỏ các khoản này: Chi ${amt(d.expenseConverted)}.`
                : "cộng theo số gốc như ứng dụng."}
          </p>
        ) : null}

        <div className={`mt-2.5 ${list.isFetching ? "opacity-70 transition-opacity" : "transition-opacity"}`}>
          {list.isPending ? (
            <LoadingBlock rows={6} />
          ) : list.isError ? (
            <ErrorState error={list.error} onRetry={() => list.refetch()} />
          ) : list.data.items.length === 0 ? (
            <EmptyState title={isFiltered(f) || q ? "Không có giao dịch khớp bộ lọc" : "Chưa có giao dịch nào"}>
              {isFiltered(f) || q ? (
                <Button variant="secondary" size="sm" onClick={() => (onFilters(ALL_TIME), setQ(""))}>
                  Xem toàn bộ lịch sử
                </Button>
              ) : (
                "Dữ liệu chỉ có trên điện thoại hoặc chưa đồng bộ sẽ chưa xuất hiện ở đây."
              )}
            </EmptyState>
          ) : (
            <>
              {list.data.items.map((t) => (
                <TxnRow key={t.id} t={t} lookups={lookups} hidden={hidden} accountId={f.accountId} onClick={() => setDetail(t)} rateMissing={missingIds.has(t.id)} />
              ))}
              <Pagination page={list.data.page} pageSize={list.data.pageSize} total={list.data.totalCount} onPage={setPage} />
            </>
          )}
        </div>
      </Panel>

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
