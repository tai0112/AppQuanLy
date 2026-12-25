"use client";

import type { CSSProperties, KeyboardEvent, ReactNode } from "react";
import { formatMoney, type CurrencyInfo } from "@/lib/format";
import type { ExpenseSlice, TrendPoint } from "./types";
import { chartUnit, MASK, MASK_SHORT, pctText, SERIES, unitNum } from "./visual";

/**
 * Biểu đồ V4 dùng chung cá nhân + quản trị (mẫu LinTin_Web_V4_Preview.html). Số liệu LUÔN hiện, không phụ thuộc rê chuột:
 * - Dòng tiền: hai cột mỗi kỳ, số trên đầu cột theo đơn vị ghi ở tiêu đề; khối hẹp (≤ 425 px) → thanh ngang, số ở cuối.
 * - Cơ cấu chi: vòng tròn, tổng chi ở tâm (bấm → mọi khoản chi), tên / % / số tiền bên cạnh.
 * - Thanh ngang (HBarList): tuần, nguồn tiền, tỷ lệ còn lại, ngân sách.
 * Mọi cột / lát / nhãn / tâm / dòng là nút bấm (chuột, chạm, Enter / Space). Ẩn số tiền → che số, % và hình.
 */

export const sliceColor = (s: ExpenseSlice, i: number) =>
  s.kind === "other" ? "var(--chart-other)" : s.kind === "uncategorized" ? "var(--chart-uncat)" : (s.color ?? SERIES[i % SERIES.length]!);

const keyActivate = (fn: () => void) => (e: KeyboardEvent) => {
  if (e.key === "Enter" || e.key === " ") {
    e.preventDefault();
    fn();
  }
};

function niceTop(max: number): number {
  if (max <= 0) return 4;
  const raw = max / 4;
  const pow = 10 ** Math.floor(Math.log10(raw));
  const step = [1, 2, 2.5, 5, 10].map((m) => m * pow).find((s) => s >= raw) ?? raw;
  return step * 4;
}

const monthOf = (key: string) => Number(key.slice(5, 7));

// ------------------------------------------------------------------ Dòng tiền

export function CashFlowChart({
  points,
  cur,
  activeKey,
  hidden = false,
  onSelect,
}: {
  points: TrendPoint[];
  cur: CurrencyInfo;
  activeKey?: string;
  hidden?: boolean;
  onSelect: (key: string, type?: 1 | 2) => void;
}) {
  const maxVal = Math.max(0, ...points.flatMap((p) => [Number(p.income), Number(p.expense)]));
  const unit = chartUnit(maxVal, cur);
  const top = niceTop(maxVal / unit.div);
  const years = new Set(points.map((p) => p.key.slice(0, 4)));
  const label = (key: string) => (years.size > 1 ? `T${monthOf(key)}/${key.slice(2, 4)}` : `T${monthOf(key)}`);
  return (
    <div className="v4-plot" role="group" aria-label={`Thu chi ${points.length} kỳ, đơn vị ${unit.name.toLowerCase()}`} data-testid="cashflow-chart">
      {[0, 1, 2, 3, 4].map((i) => (
        <div key={i} className="v4-tick" style={{ bottom: `${i * 25}%` }} aria-hidden>
          <small>{hidden ? "" : Number(((i * top) / 4).toFixed(2)).toLocaleString("vi-VN")}</small>
        </div>
      ))}
      {points.map((p, i) => {
        const full = `${monthOf(p.key)}/${p.key.slice(0, 4)}`;
        return (
          <div key={p.key} className="v4-pair" data-active={p.key === activeKey || undefined} style={{ "--i": i } as CSSProperties}>
            <button type="button" className="v4-pair-label" data-active={p.key === activeKey || undefined} onClick={() => onSelect(p.key)} aria-label={`Mở mọi khoản thu và chi kỳ ${full}`}>
              {label(p.key)}
            </button>
            {([2, 1] as const).map((t) => {
              const v = Number(t === 2 ? p.income : p.expense);
              const pct = hidden ? 32 : Math.min(100, (v / unit.div / top) * 100);
              const name = t === 2 ? "Thu" : "Chi";
              return (
                <button
                  key={t}
                  type="button"
                  className="v4-column"
                  data-testid={`bar-${p.key}-${t === 2 ? "in" : "out"}`}
                  aria-label={`${name} tháng ${full}: ${hidden ? "đang ẩn số tiền" : formatMoney(String(v), cur)} — mở danh sách`}
                  onClick={() => onSelect(p.key, t)}
                  style={{ "--v": `${pct}%`, "--c": t === 2 ? "var(--chart-in)" : "var(--chart-out)" } as CSSProperties}
                >
                  <span aria-hidden>{hidden ? MASK_SHORT : unitNum(v, unit.div)}</span>
                  <i aria-hidden className={hidden ? "masked-shape" : undefined} />
                </button>
              );
            })}
          </div>
        );
      })}
    </div>
  );
}

export function cashFlowSub(points: TrendPoint[], cur: CurrencyInfo) {
  const maxVal = Math.max(0, ...points.flatMap((p) => [Number(p.income), Number(p.expense)]));
  return `${points.length} tháng gần nhất · ${chartUnit(maxVal, cur).name}`;
}

export function CashFlowLegend() {
  return (
    <div className="v4-legend" aria-hidden>
      <span>
        <i className="v4-dot" style={{ background: "var(--chart-in)" }} />
        Thu
      </span>
      <span>
        <i className="v4-dot" style={{ background: "var(--chart-out)" }} />
        Chi
      </span>
    </div>
  );
}

// ------------------------------------------------------------------ Cơ cấu chi

export function ExpenseDonut({
  slices,
  total,
  cur,
  hidden = false,
  onSelect,
  onSelectTotal,
}: {
  slices: ExpenseSlice[];
  total: string;
  cur: CurrencyInfo;
  hidden?: boolean;
  onSelect: (s: ExpenseSlice) => void;
  onSelectTotal?: () => void;
}) {
  const items = slices.filter((s) => Number(s.amount) > 0);
  const sum = Number(total) || items.reduce((p, s) => p + Number(s.amount), 0);
  const unit = chartUnit(sum, cur);
  const lens = items.map((s) => (hidden ? 100 / items.length : (Number(s.amount) / sum) * 100));
  const offs = lens.map((_, i) => lens.slice(0, i).reduce((p, x) => p + x, 0));
  const full = (v: string) => (hidden ? MASK : formatMoney(v, cur));
  return (
    <div className="v4-donuts" data-testid="expense-donut">
      <div className="v4-donut">
        <svg viewBox="0 0 120 120" role="group" aria-label="Cơ cấu chi theo nhóm">
          {items.map((s, i) => {
            const len = lens[i]!;
            const o = offs[i]!;
            const dash = Math.max(0.05, len - (items.length > 1 ? 0.65 : 0));
            const p = (Number(s.amount) / sum) * 100;
            const aria = hidden ? `${s.name} (đang ẩn số tiền) — mở danh sách` : `${s.name}: ${formatMoney(s.amount, cur)}, ${pctText(p)} tổng chi — mở danh sách`;
            return (
              <circle
                key={s.categoryId ?? s.kind}
                cx="60"
                cy="60"
                r="49"
                pathLength={100}
                fill="none"
                stroke={sliceColor(s, i)}
                strokeDasharray={`${dash} ${100 - dash}`}
                strokeWidth="15"
                strokeDashoffset={-o}
                role="button"
                tabIndex={0}
                aria-label={aria}
                className={hidden ? "masked-shape" : undefined}
                onClick={() => onSelect(s)}
                onKeyDown={keyActivate(() => onSelect(s))}
              >
                <title>{aria}</title>
              </circle>
            );
          })}
        </svg>
        <button
          type="button"
          className="v4-core"
          onClick={onSelectTotal}
          disabled={!onSelectTotal}
          aria-label={hidden ? "Tổng chi (đang ẩn) — mở mọi khoản chi trong kỳ" : `Tổng chi ${formatMoney(total, cur)} — mở mọi khoản chi trong kỳ`}
          data-testid="donut-total"
        >
          <small>Tổng chi</small>
          {hidden ? MASK_SHORT : `${unitNum(sum, unit.div)}${unit.short ? ` ${unit.short}` : ""}`}
        </button>
      </div>
      <div className="v4-cat" role="list" aria-label="Chú giải cơ cấu chi">
        {items.map((s, i) => {
          const p = (Number(s.amount) / sum) * 100;
          return (
            <div role="listitem" key={s.categoryId ?? s.kind}>
              <button type="button" className="hov" onClick={() => onSelect(s)} data-testid={`slice-${s.kind === "category" ? s.categoryId : s.kind}`}>
                <span className="v4-cat-row">
                  <span className="flex min-w-0 items-center gap-[7px]">
                    <i className="v4-dot" style={{ background: sliceColor(s, i) }} aria-hidden />
                    <span className="truncate">{s.name}</span>
                  </span>
                  <b>{pctText(p, hidden)}</b>
                </span>
                <small className="money !text-left">{full(s.amount)}</small>
              </button>
            </div>
          );
        })}
      </div>
    </div>
  );
}

// ------------------------------------------------------------------ Thanh ngang dùng chung

export interface HBar {
  key: string;
  label: ReactNode;
  /** Độ dài thanh (giá trị tuyệt đối). */
  value: number;
  /** Số hiển thị ở cuối dòng (đã định dạng / che). */
  valueText: string;
  color: string;
  /** Dòng phụ dưới thanh (vd "đã chi / hạn mức"). */
  sub?: ReactNode;
  /** Thanh đầy theo tỷ lệ riêng (0..100) thay vì so với giá trị lớn nhất. */
  percent?: number;
  danger?: boolean;
  ariaLabel: string;
  /** Không có → dòng chỉ đọc (vd. không có quyền xem danh sách giao dịch). */
  onSelect?: () => void;
  testId?: string;
}

export function HBarList({ items, hidden = false, empty = "Chưa có số liệu" }: { items: HBar[]; hidden?: boolean; empty?: string }) {
  if (!items.length) return <div className="v4-empty">{empty}</div>;
  const max = Math.max(1, ...items.map((x) => Math.abs(x.value)));
  return (
    <div className="v4-bars" role="list">
      {items.map((x, i) => {
        const width = hidden ? 40 : x.percent !== undefined ? Math.max(0, Math.min(100, x.percent)) : (Math.abs(x.value) / max) * 100;
        const body = (
          <>
            <span className="flex items-center justify-between gap-3">
              <span className="min-w-0 truncate">{x.label}</span>
              <b className={`money shrink-0 ${x.danger ? "text-expense" : ""}`}>{x.valueText}</b>
            </span>
            <span className="v4-track block" aria-hidden>
              <i className={hidden ? "masked-shape" : undefined} style={{ width: `${width}%`, background: x.color }} />
            </span>
            {x.sub && <small className="block text-[13px] text-muted">{x.sub}</small>}
          </>
        );
        return (
          <div role="listitem" key={x.key} style={{ "--i": i } as CSSProperties}>
            {x.onSelect ? (
              <button type="button" className="v4-barrow hov" onClick={x.onSelect} aria-label={x.ariaLabel} data-testid={x.testId}>
                {body}
              </button>
            ) : (
              <div className="v4-barrow" aria-label={x.ariaLabel} data-testid={x.testId}>
                {body}
              </div>
            )}
          </div>
        );
      })}
    </div>
  );
}
