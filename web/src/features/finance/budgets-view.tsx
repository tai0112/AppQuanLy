"use client";

import { useMemo, useState, type ReactNode } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { ErrorState, LoadingBlock } from "@/components/ui/states";
import { Drawer } from "@/components/ui/drawer";
import { Button } from "@/components/ui/button";
import { Field, Input, Select } from "@/components/ui/field";
import { Icon } from "@/components/shell/icons";
import { useMask } from "@/components/shell/shell";
import { BffError } from "@/lib/bff";
import { currencyInfo, formatMoney, parseMoneyInput, type CurrencyInfo } from "@/lib/format";
import { periodOf } from "@/lib/period";
import type { TxnFilters } from "@/lib/txn-filters";
import { scopeKey, usePlanLookups, uuidv7, type PlanLookups } from "./api";
import type { BudgetBar } from "./analysis-view";
import { FinanceHeader, PeriodSelect } from "./finance-header";
import { useRestoreScroll } from "./back-nav";
import { HBarList, type HBar } from "./charts";
import {
  budgetAt,
  budgetFilter,
  budgetTitle,
  createBudget,
  isOverBudget,
  PERIOD_LABEL,
  SCOPE_LABEL,
  sortBudgets,
  updateBudget,
  useBudgets,
  type BudgetInput,
  type BudgetOverview,
  type BudgetUsage,
} from "./plan";
import { categoryIcon, IconBadge, LinkButton, MASK, money, Panel, pctText, SERIES } from "./visual";
import { canWritePlanIn, type FinanceScope } from "./types";

const ddmm = (iso: string) => new Date(iso).toLocaleDateString("vi-VN", { day: "2-digit", month: "2-digit" });

/** Mức sử dụng định mức → dòng biểu đồ "Mức sử dụng ngân sách" (dùng chung màn Ngân sách và Phân tích). Nhóm chưa có hạn mức đứng sau. */
export function budgetBars(o: BudgetOverview, m: string): BudgetBar[] {
  const period: TxnFilters["period"] = { kind: "month", key: m };
  return [
    ...sortBudgets(o.budgets.filter((b) => b.isActive)).map(
      (b): BudgetBar => ({
        key: b.id,
        name: budgetTitle(b) + (b.period !== 3 ? ` (${PERIOD_LABEL[b.period]?.toLowerCase()})` : ""),
        spent: b.spent,
        limit: b.limit,
        currencyCode: b.currencyCode,
        color: b.refColor,
        missing: b.missingCount,
        filter: budgetFilter(b),
        testId: `budget-${b.id}`,
      }),
    ),
    ...o.unbudgeted.map(
      (u): BudgetBar => ({
        key: `none-${u.categoryId ?? "uncategorized"}`,
        name: u.name,
        spent: u.spent,
        limit: null,
        currencyCode: o.baseCurrency,
        color: u.color,
        filter: u.categoryId ? { period, type: 1, categoryId: u.categoryId } : { period, type: 1, group: "uncategorized" },
        testId: `unbudgeted-${u.categoryId ?? "uncategorized"}`,
      }),
    ),
  ];
}

/** Dữ liệu ngân sách cho biểu đồ thứ 6 của Phân tích (chỉ khi có quyền; lỗi / thiếu quyền → không vẽ thẻ, không thay bằng 0). */
export function useAnalysisBudgets(scope: FinanceScope, m: string, startDay: number, enabled: boolean): BudgetBar[] | undefined {
  const at = useMemo(() => budgetAt(m, startDay), [m, startDay]);
  const q = useBudgets(scope, at, enabled);
  return useMemo(() => (enabled && q.data ? budgetBars(q.data, m) : undefined), [enabled, q.data, m]);
}

/** Một dòng định mức (thanh tỷ lệ thật, đỏ khi đạt / vượt 100% như ứng dụng, số tiền đầy đủ không cần rê chuột). onOpen không có → chỉ đọc. */
export function budgetHBar(b: BudgetBar, i: number, hidden: boolean, currencies: CurrencyInfo[] | undefined, onOpen: ((f: TxnFilters) => void) | undefined): HBar {
  const cur = currencyInfo(b.currencyCode, currencies);
  const spent = Number(b.spent);
  const lim = b.limit === null ? null : Number(b.limit);
  const p = lim && lim > 0 ? (spent / lim) * 100 : null;
  const over = isOverBudget(spent, lim);
  const sub = hidden
    ? MASK
    : `${formatMoney(b.spent, cur)}${lim !== null ? ` / ${formatMoney(b.limit, cur)}` : ""}${over ? ` · Vượt ${formatMoney(String(spent - lim!), cur)}` : ""}${b.missing ? ` · ${b.missing} khoản thiếu tỷ giá` : ""}`;
  return {
    key: b.key,
    label: b.name,
    value: spent,
    percent: p ?? undefined,
    valueText: p === null ? (b.limit === null ? "Chưa có hạn mức" : "—") : pctText(p, hidden),
    color: over ? "var(--expense)" : (b.color ?? SERIES[i % SERIES.length]!),
    danger: over,
    sub,
    ariaLabel: `${b.limit === null ? "Chưa có hạn mức" : "Ngân sách"} ${b.name}: ${hidden ? "đang ẩn" : sub}${onOpen ? " — mở các khoản chi tính vào hạn mức" : ""}`,
    onSelect: onOpen ? () => onOpen(b.filter) : undefined,
    testId: b.testId,
  };
}

export interface BudgetsViewProps {
  scope: FinanceScope;
  period: string;
  onPeriod: (m: string) => void;
  /** Mở danh sách giao dịch khớp. Không có (thiếu quyền xem giao dịch) → dòng chỉ đọc, không suy ra quyền xem giao dịch. */
  onOpen?: (f: TxnFilters) => void;
  title?: string;
  subtitle?: ReactNode;
}

/**
 * Ngân sách V4 (mẫu "Ngân sách"): mức sử dụng từng định mức thật (đã chi / hạn mức / tỷ lệ, cảnh báo vượt 100%), nhóm chi chưa có hạn mức
 * hiển thị riêng, tiêu đề "Ngân sách còn lại / Vượt ngân sách" và các khoản chi lớn nhất của kỳ. Bấm một dòng → đúng danh sách khoản chi tính vào
 * hạn mức đó. Quản trị viên: cùng giao diện, chỉ đọc.
 */
export function BudgetsView(props: BudgetsViewProps) {
  // Không dùng /finance/lookups (cần quyền Giao dịch): chỉ ngày bắt đầu kỳ + tiền tệ theo quyền Định mức
  const lookups = usePlanLookups(props.scope, "budgets");
  if (lookups.isPending) return <LoadingBlock rows={6} />;
  if (lookups.isError) return <ErrorState error={lookups.error} onRetry={() => lookups.refetch()} />;
  return <Inner {...props} lookups={lookups.data} />;
}

function Inner({ scope, period: m, onPeriod, onOpen, title, subtitle, lookups }: BudgetsViewProps & { lookups: PlanLookups }) {
  const [hidden] = useMask();
  const startDay = lookups.settings.monthStartDay;
  const p = useMemo(() => periodOf(m, startDay), [m, startDay]);
  const at = useMemo(() => budgetAt(m, startDay), [m, startDay]);
  const q = useBudgets(scope, at);
  const [manage, setManage] = useState(false);
  const [editing, setEditing] = useState<BudgetUsage | "new" | null>(null);
  const [seq, setSeq] = useState(0);
  const canWrite = canWritePlanIn(scope);
  const qc = useQueryClient();
  useRestoreScroll(!!q.data);

  const header = <FinanceHeader title={title} subtitle={subtitle} period={<PeriodSelect value={m} startDay={startDay} onChange={onPeriod} />} />;
  if (q.isPending)
    return (
      <div>
        {header}
        <LoadingBlock rows={6} />
      </div>
    );
  if (q.isError)
    return (
      <div>
        {header}
        <ErrorState error={q.error} onRetry={() => q.refetch()} />
      </div>
    );
  const o = q.data;
  const base = currencyInfo(o.baseCurrency, lookups.currencies);
  const active = o.budgets.filter((b) => b.isActive);
  const bars = budgetBars(o, m);
  const limited = bars.filter((b) => b.limit !== null);
  const unlimited = bars.filter((b) => b.limit === null);
  const missing = [...new Set([...o.missingRateCurrencies, ...o.budgets.flatMap((b) => b.missingPairs.map((x) => x.split("→")[0]!))])];
  const h = o.headline;
  const openEdit = (b: BudgetUsage | "new") => {
    setEditing(b);
    setSeq((n) => n + 1);
  };

  return (
    <div>
      {header}
      {missing.length ? (
        <p className="mb-[19px] rounded-xl border border-amber-500/30 bg-amber-500/10 px-3 py-2 text-sm text-amber-800 dark:text-amber-200" role="status" data-testid="budget-missing-fx">
          Chưa có tỷ giá cho {missing.join(", ")}: định mức chỉ cộng phần quy đổi được (giống ứng dụng) và ghi rõ số khoản còn thiếu.
        </p>
      ) : null}
      <div className="v4-grid equal">
        <Panel
          title="Mức sử dụng ngân sách"
          sub={p.label}
          action={canWrite ? <LinkButton onClick={() => setManage(true)} testId="budget-manage">{active.length ? "Sửa hạn mức" : "Thêm hạn mức"}</LinkButton> : undefined}
        >
          {limited.length ? (
            <div data-testid="budget-list">
              <HBarList hidden={hidden} items={limited.map((b, i) => budgetHBar(b, i, hidden, lookups.currencies, onOpen))} />
            </div>
          ) : (
            <div className="v4-empty" data-testid="budget-empty">
              Chưa đặt hạn mức nào.{canWrite ? " Thêm hạn mức để theo dõi mức chi của từng danh mục." : ""}
            </div>
          )}
          {unlimited.length > 0 && (
            <div className="mt-4" data-testid="unbudgeted">
              <h3 className="text-sm font-semibold">Chưa có hạn mức</h3>
              <p className="text-[13px] text-muted">Nhóm chi trong kỳ chưa thuộc định mức danh mục nào</p>
              <HBarList hidden={hidden} items={unlimited.map((b, i) => budgetHBar(b, i + limited.length, hidden, lookups.currencies, onOpen))} />
            </div>
          )}
        </Panel>
        <Panel
          title={h ? (h.over ? "Vượt ngân sách" : "Ngân sách còn lại") : "Ngân sách còn lại"}
          sub={h ? `${h.kind === "total" ? "Hạn mức tổng mỗi tháng" : `Tổng ${h.budgetCount} hạn mức danh mục mỗi tháng`} · ${money(h.limit, base, hidden)}` : "Chưa có hạn mức theo tháng"}
        >
          {h ? (
            <>
              <p className={`v4-big money ${h.over ? "text-expense" : "text-income"}`} data-testid="budget-headline">
                {money(h.remaining.replace(/^-/, ""), base, hidden)}
              </p>
              <small className="text-[13px] text-muted">
                Đã chi {money(h.spent, base, hidden)} / {money(h.limit, base, hidden)}
              </small>
            </>
          ) : (
            <p className="v4-empty">Đặt hạn mức tổng hoặc theo danh mục (chu kỳ tháng) để xem phần còn lại của kỳ.</p>
          )}
          <h2 className="mt-[18px] text-[17px] font-semibold tracking-tight">Các khoản chi lớn nhất</h2>
          {o.topExpenses.length ? (
            <div className="mt-1" data-testid="top-expenses">
              {o.topExpenses.map((t) => {
                const cat = o.categories.find((c) => c.id === t.categoryId);
                const parent = cat?.parentId ? o.categories.find((c) => c.id === cat.parentId) : undefined;
                const cur = currencyInfo(t.currencyCode, lookups.currencies);
                const Row = onOpen ? "button" : "div";
                return (
                  <Row
                    key={t.id}
                    {...(onOpen ? { type: "button" as const } : {})}
                    className="v4-item"
                    data-testid="top-expense"
                    onClick={
                      onOpen
                        ? () => onOpen(t.categoryId ? { period: { kind: "month", key: m }, type: 1, categoryId: t.categoryId } : { period: { kind: "month", key: m }, type: 1, group: "uncategorized" })
                        : undefined
                    }
                  >
                    <IconBadge icon={categoryIcon(cat?.icon ?? parent?.icon, 1)} color={cat?.color ?? parent?.color ?? "var(--expense)"} />
                    <span className="min-w-0 flex-1 [overflow-wrap:anywhere]">
                      <b>{t.note?.trim() || t.categoryName || "Chưa phân loại"}</b>
                      <small>{[ddmm(t.occurredAt), t.accountName, t.note?.trim() ? (t.categoryName ?? "Chưa phân loại") : null].filter(Boolean).join(" · ")}</small>
                    </span>
                    <strong className="text-expense">{hidden ? MASK : `−${formatMoney(t.amount, cur)}`}</strong>
                    {onOpen && <Icon name="right" size={14} className="shrink-0 text-muted" />}
                  </Row>
                );
              })}
            </div>
          ) : (
            <div className="v4-empty">Chưa có khoản chi trong kỳ</div>
          )}
        </Panel>
      </div>
      {canWrite && (
        <>
          <Drawer open={manage && editing === null} onClose={() => setManage(false)} title="Hạn mức chi tiêu">
            <div className="flex flex-col gap-2" data-testid="budget-manage-list">
              {o.budgets.length === 0 && <p className="text-sm text-muted">Chưa có hạn mức.</p>}
              {o.budgets.map((b) => (
                <div key={b.id} className="flex items-center justify-between gap-3 rounded-xl border border-soft px-3 py-2">
                  <span className="min-w-0">
                    <b className={b.isActive ? "" : "text-muted"}>{budgetTitle(b)}</b>
                    <small className="block text-[13px] text-muted">
                      {SCOPE_LABEL[b.scope]} · {PERIOD_LABEL[b.period]} · {hidden ? MASK : formatMoney(b.limit, currencyInfo(b.currencyCode, lookups.currencies))}
                      {b.isActive ? "" : " · Đang tắt"}
                    </small>
                  </span>
                  <Button variant="secondary" size="sm" onClick={() => openEdit(b)} data-testid={`budget-edit-${b.id}`}>
                    Sửa
                  </Button>
                </div>
              ))}
              <div className="pt-2">
                <Button onClick={() => openEdit("new")} data-testid="budget-add">
                  <Icon name="plus" /> Thêm hạn mức
                </Button>
              </div>
            </div>
          </Drawer>
          <BudgetForm
            key={seq}
            open={editing !== null}
            initial={editing === "new" ? null : editing}
            overview={o}
            base={base}
            onClose={() => setEditing(null)}
            onSaved={async () => {
              // Làm mới mọi dữ liệu của chủ dữ liệu (định mức, phân tích …)
              await qc.invalidateQueries({ queryKey: scopeKey(scope) });
              setEditing(null);
            }}
          />
        </>
      )}
    </div>
  );
}

function BudgetForm({
  open,
  initial,
  overview,
  base,
  onClose,
  onSaved,
}: {
  open: boolean;
  initial: BudgetUsage | null;
  overview: BudgetOverview;
  base: CurrencyInfo;
  onClose: () => void;
  onSaved: () => Promise<void>;
}) {
  const newId = useMemo(() => (open && !initial ? uuidv7() : ""), [open, initial]);
  const [name, setName] = useState(initial?.name ?? "");
  const [scopeV, setScopeV] = useState<number>(initial?.scope ?? 2);
  const [refId, setRefId] = useState<string>(initial?.refId ?? "");
  const [periodV, setPeriodV] = useState<number>(initial?.period ?? 3);
  const [limit, setLimit] = useState(initial ? formatMoney(initial.limit, { ...base, symbol: "" }).trim() : "");
  const [warn, setWarn] = useState(String(initial?.warnPercent ?? 80));
  const [isActive, setIsActive] = useState(initial?.isActive ?? true);
  const [version, setVersion] = useState(initial?.version ?? "");
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const cats = overview.categories;
  const parents = cats.filter((c) => !c.parentId || !cats.some((p) => p.id === c.parentId));
  const accounts = overview.accounts.filter((a) => !a.isArchived || a.id === initial?.refId);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    const fe: Record<string, string> = {};
    const amount = parseMoneyInput(limit, base.decimals);
    if (!amount || Number(amount) <= 0) fe.limitAmount = "Nhập hạn mức lớn hơn 0";
    if (scopeV !== 1 && !refId) fe.refId = scopeV === 2 ? "Chọn danh mục chi" : "Chọn nguồn tiền";
    const w = Number(warn);
    if (!Number.isInteger(w) || w < 1 || w > 100) fe.warnPercent = "1–100";
    setErrors(fe);
    if (Object.keys(fe).length) return;
    const v: BudgetInput = { name: name.trim(), scope: scopeV, refId: scopeV === 1 ? null : refId, period: periodV, limitAmount: amount!, warnPercent: w };
    setBusy(true);
    setError(null);
    try {
      if (initial) await updateBudget(initial.id, version, { ...v, isActive });
      else await createBudget(newId, v);
      await onSaved();
    } catch (err) {
      if (err instanceof BffError && err.status === 409) {
        const cur = (err.details as { current?: BudgetUsage } | null)?.current;
        if (cur) setVersion(cur.version);
        setError(`${err.message}${cur ? ` Bản hiện tại: hạn mức ${formatMoney(cur.limit, base)}. Bấm Lưu lần nữa để ghi đè bằng nội dung đang nhập.` : ""}`);
      } else if (err instanceof BffError && err.status === 422 && err.code === "VALIDATION_ERROR" && Object.keys(err.fieldErrors).length) {
        setErrors(err.fieldErrors);
      } else setError(err instanceof BffError ? err.message : "Không lưu được");
    } finally {
      setBusy(false);
    }
  }

  return (
    <Drawer open={open} onClose={onClose} title={initial ? "Sửa hạn mức" : "Thêm hạn mức"}>
      <form className="flex flex-col gap-3" onSubmit={submit} noValidate data-testid="budget-form">
        {error && (
          <p role="alert" className="rounded-xl bg-expense/10 px-3 py-2 text-sm text-expense">
            {error}
          </p>
        )}
        <Field label="Tên hạn mức" error={errors.name}>
          {(id, d) => <Input id={id} aria-describedby={d} value={name} maxLength={100} placeholder="VD: Ăn uống tháng" onChange={(e) => setName(e.target.value)} />}
        </Field>
        <Field label="Áp dụng cho" error={errors.scope}>
          {(id) => (
            <Select
              id={id}
              value={scopeV}
              onChange={(e) => {
                setScopeV(Number(e.target.value));
                setRefId("");
              }}
            >
              <option value={2}>Một danh mục chi</option>
              <option value={1}>Tổng chi tiêu</option>
              <option value={3}>Một nguồn tiền</option>
            </Select>
          )}
        </Field>
        {scopeV === 2 && (
          <Field label="Danh mục chi" error={errors.refId}>
            {(id, d) => (
              <Select id={id} aria-describedby={d} aria-invalid={!!errors.refId} value={refId} onChange={(e) => setRefId(e.target.value)} data-testid="budget-ref">
                <option value="">— Chọn danh mục —</option>
                {parents.map((c) => (
                  <optgroup key={c.id} label={c.name}>
                    <option value={c.id}>{c.name} (cả nhóm)</option>
                    {cats
                      .filter((x) => x.parentId === c.id)
                      .map((x) => (
                        <option key={x.id} value={x.id}>
                          {x.name}
                        </option>
                      ))}
                  </optgroup>
                ))}
              </Select>
            )}
          </Field>
        )}
        {scopeV === 3 && (
          <Field label="Nguồn tiền" error={errors.refId}>
            {(id, d) => (
              <Select id={id} aria-describedby={d} aria-invalid={!!errors.refId} value={refId} onChange={(e) => setRefId(e.target.value)}>
                <option value="">— Chọn nguồn tiền —</option>
                {accounts.map((a) => (
                  <option key={a.id} value={a.id}>
                    {a.name}
                  </option>
                ))}
              </Select>
            )}
          </Field>
        )}
        <div className="grid grid-cols-2 gap-3">
          <Field label="Chu kỳ" error={errors.period}>
            {(id) => (
              <Select id={id} value={periodV} onChange={(e) => setPeriodV(Number(e.target.value))}>
                {[3, 2, 1, 4].map((k) => (
                  <option key={k} value={k}>
                    {PERIOD_LABEL[k]}
                  </option>
                ))}
              </Select>
            )}
          </Field>
          <Field label={`Hạn mức (${base.symbol})`} error={errors.limitAmount}>
            {(id, d) => (
              <Input id={id} aria-describedby={d} aria-invalid={!!errors.limitAmount} inputMode="decimal" value={limit} onChange={(e) => setLimit(e.target.value)} data-testid="budget-limit" />
            )}
          </Field>
        </div>
        <Field label="Cảnh báo khi đạt (%)" error={errors.warnPercent} hint="Mặc định 80% như ứng dụng">
          {(id, d) => <Input id={id} aria-describedby={d} inputMode="numeric" value={warn} onChange={(e) => setWarn(e.target.value)} />}
        </Field>
        {initial && (
          <label className="flex items-center gap-2 text-sm">
            <input type="checkbox" checked={isActive} onChange={(e) => setIsActive(e.target.checked)} /> Đang bật
          </label>
        )}
        <p className="text-[13px] text-muted">Hạn mức tính theo tiền chính ({base.code}). Khoản chi ngoại tệ được quy đổi theo tỷ giá đã nhập trong ứng dụng.</p>
        <div className="flex justify-end gap-2 pt-1">
          <Button type="button" variant="ghost" onClick={onClose}>
            Hủy
          </Button>
          <Button type="submit" busy={busy} data-testid="budget-save">
            Lưu hạn mức
          </Button>
        </div>
      </form>
    </Drawer>
  );
}
