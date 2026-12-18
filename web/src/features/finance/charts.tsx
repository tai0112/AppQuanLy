"use client";

import type { KeyboardEvent } from "react";
import { formatCompact, formatMoney, type CurrencyInfo } from "@/lib/format";
import type { ExpenseSlice, TrendPoint } from "./types";

/**
 * Biểu đồ tài chính dùng chung cho cá nhân và quản trị. Số liệu LUÔN hiện (không phụ thuộc rê chuột / tooltip):
 * - Cột đôi thu / chi: số gọn trên đỉnh từng cột + đơn vị ở chú thích; màn hẹp → thanh ngang có số đầy đủ ở cuối.
 * - Vòng tròn cơ cấu chi: nhãn ngoài (tên, số tiền, %), tổng ở tâm; chú giải có số + % (màn hẹp chỉ còn chú giải dạng thanh).
 * Mỗi cột / nhãn / lát / dòng chú giải là nút bấm (chuột, chạm, Enter / Space). Có bảng số liệu đầy đủ thay thế.
 */

/** Bảng màu phân loại đã kiểm tra CVD theo thứ tự cố định (dùng khi danh mục không có màu riêng). */
const SERIES = ["#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#008a17", "#6a4ce2", "#ec4647"];
const OTHER = "#98a2b3";

export const sliceColor = (s: ExpenseSlice, i: number) => (s.kind === "other" ? OTHER : s.kind === "uncategorized" ? "#b8bfcc" : (s.color ?? SERIES[i % SERIES.length]!));

const keyActivate = (fn: () => void) => (e: KeyboardEvent) => {
  if (e.key === "Enter" || e.key === " ") {
    e.preventDefault();
    fn();
  }
};

const monthLabel = (key: string) => {
  const [y, m] = key.split("-");
  return { short: `T${Number(m)}`, year: y ?? "" };
};

/** Số nhãn ở một bên vòng tròn (theo góc giữa của lát) → chiều cao đủ để không chồng nhãn. */
function placedCount(slices: ExpenseSlice[], right: boolean) {
  const total = slices.reduce((p, s) => p + Number(s.amount), 0) || 1;
  const ends = cumulative(slices.map((s) => Number(s.amount)));
  return slices.filter((s, i) => {
    const mid = ((ends[i]! - Number(s.amount) / 2) / total) * Math.PI * 2;
    return Math.sin(mid) >= 0 === right;
  }).length;
}

/** Tổng cộng dồn: [a, a+b, a+b+c, …]. */
const cumulative = (xs: number[]) => xs.map((_, i) => xs.slice(0, i + 1).reduce((p, x) => p + x, 0));

const pct = (part: number, total: number) => (total > 0 ? (part / total) * 100 : 0);
const pctText = (v: number) => `${v.toLocaleString("vi-VN", { maximumFractionDigits: v < 10 ? 1 : 0 })}%`;

// ------------------------------------------------------------------ Cột đôi thu / chi

export function TrendChart({ points, cur, activeKey, onSelect }: { points: TrendPoint[]; cur: CurrencyInfo; activeKey?: string; onSelect: (key: string, type: 1 | 2) => void }) {
  const max = Math.max(1, ...points.flatMap((p) => [Number(p.income), Number(p.expense)]));
  const W = 600;
  const H = 250;
  const top = 26;
  const base = H - 40;
  const slot = W / points.length;
  const bw = Math.min(34, slot * 0.32);
  const gap = Math.min(16, slot * 0.16);
  const bars: { p: TrendPoint; type: 1 | 2; x: number; v: number }[] = [];
  points.forEach((p, i) => {
    const cx = slot * i + slot / 2;
    bars.push({ p, type: 2, x: cx - gap / 2 - bw, v: Number(p.income) });
    bars.push({ p, type: 1, x: cx + gap / 2, v: Number(p.expense) });
  });
  const full = (v: string) => formatMoney(v, cur);

  return (
    <figure className="flex flex-col gap-3">
      <figcaption className="flex flex-wrap items-center justify-between gap-2 text-xs text-muted">
        <span className="flex items-center gap-3">
          <Legend color="var(--color-income)" label="Thu" />
          <Legend color="var(--color-expense)" label="Chi" />
        </span>
        <span>
          Đơn vị: {cur.symbol} ({cur.code}) · tỷ = tỷ, tr = triệu, k = nghìn
        </span>
      </figcaption>

      {/* Desktop / máy tính bảng: SVG cột đôi */}
      <svg viewBox={`0 0 ${W} ${H}`} className="hidden w-full sm:block" role="group" aria-label="Thu chi theo kỳ">
        {[0.25, 0.5, 0.75].map((f) => (
          <line key={f} x1={0} x2={W} y1={base - (base - top) * f} y2={base - (base - top) * f} stroke="var(--border)" strokeDasharray="3 4" />
        ))}
        <line x1={0} x2={W} y1={base} y2={base} stroke="var(--border)" />
        {bars.map(({ p, type, x, v }) => {
          const h = v > 0 ? Math.max(2, ((base - top) * v) / max) : 0;
          const value = type === 2 ? p.income : p.expense;
          const active = activeKey === p.key;
          const label = `${type === 2 ? "Thu" : "Chi"} ${monthLabel(p.key).short}/${p.key.slice(0, 4)}: ${full(value)} — mở danh sách`;
          return (
            <g
              key={`${p.key}-${type}`}
              role="button"
              tabIndex={0}
              aria-label={label}
              className="chart-hit cursor-pointer"
              onClick={() => onSelect(p.key, type)}
              onKeyDown={keyActivate(() => onSelect(p.key, type))}
            >
              <title>{label}</title>
              {/* vùng bấm lớn hơn cột (gồm cả nhãn số) */}
              <rect x={x - 4} y={top - 22} width={bw + 8} height={base - top + 22} fill="transparent" />
              <rect
                x={x}
                y={base - h}
                width={bw}
                height={h}
                rx={4}
                className="chart-bar"
                fill={type === 2 ? "var(--color-income)" : "var(--color-expense)"}
                opacity={activeKey && !active ? 0.45 : 1}
              />
              <text x={x + bw / 2} y={base - h - 6} textAnchor="middle" fontSize={11.5} fill="var(--text)" className="tabular-nums">
                {formatCompact(value, { ...cur, symbol: "" }).trim()}
              </text>
            </g>
          );
        })}
        {points.map((p, i) => {
          const m = monthLabel(p.key);
          return (
            <text key={p.key} x={slot * i + slot / 2} y={base + 19} textAnchor="middle" fontSize={13} fill={activeKey === p.key ? "var(--text)" : "var(--muted)"} fontWeight={activeKey === p.key ? 600 : 400}>
              {m.short}/{m.year.slice(2)}
            </text>
          );
        })}
      </svg>

      {/* Điện thoại: thanh ngang, số đầy đủ ở cuối */}
      <ul className="flex flex-col gap-3 sm:hidden">
        {[...points].reverse().map((p) => {
          const m = monthLabel(p.key);
          return (
            <li key={p.key} className="flex flex-col gap-1">
              <p className={`text-xs ${activeKey === p.key ? "font-semibold" : "text-muted"}`}>
                Kỳ {m.short}/{m.year}
              </p>
              {([2, 1] as const).map((type) => {
                const value = type === 2 ? p.income : p.expense;
                return (
                  <button key={type} type="button" onClick={() => onSelect(p.key, type)} className="flex min-h-11 items-center gap-2 rounded-lg px-1 text-left text-sm hover:bg-black/5 dark:hover:bg-white/5">
                    <span className="w-7 shrink-0 text-xs text-muted">{type === 2 ? "Thu" : "Chi"}</span>
                    <span className="h-3 min-w-0 flex-1 rounded-full surface-2">
                      <span
                        className="chart-bar block h-3 rounded-full"
                        style={{ width: `${Math.max(Number(value) > 0 ? 2 : 0, (Number(value) / max) * 100)}%`, background: type === 2 ? "var(--color-income)" : "var(--color-expense)" }}
                      />
                    </span>
                    <span className="money shrink-0 text-xs font-medium">{full(value)}</span>
                  </button>
                );
              })}
            </li>
          );
        })}
      </ul>

      <DataTable
        caption="Bảng số liệu thu chi theo kỳ"
        headers={["Kỳ", "Thu", "Chi", "Chênh lệch"]}
        rows={points.map((p) => [`${monthLabel(p.key).short}/${p.key.slice(0, 4)}`, full(p.income), full(p.expense), formatMoney(p.net, cur, { sign: true })])}
      />
    </figure>
  );
}

// ------------------------------------------------------------------ Vòng tròn cơ cấu chi

export function ExpenseDonut({ slices, total, cur, onSelect }: { slices: ExpenseSlice[]; total: string; cur: CurrencyInfo; onSelect: (s: ExpenseSlice) => void }) {
  const sum = Number(total);
  // viewBox gần kích thước hiển thị thật trong cột 40% (≈ 1 đơn vị = 1px) → chữ không bị thu nhỏ
  const W = 420;
  const H = Math.max(240, Math.ceil(Math.max(placedCount(slices, true), placedCount(slices, false)) * 38 + 30));
  const cx = W / 2;
  const cy = H / 2;
  const R = 66;
  const r = 44;
  const ends = cumulative(slices.map((s) => Number(s.amount)));
  const arcs = slices.map((s, i) => {
    const v = Number(s.amount);
    const a0 = ((ends[i]! - v) / sum) * Math.PI * 2;
    const a1 = (ends[i]! / sum) * Math.PI * 2;
    return { s, i, v, a0, a1, mid: (a0 + a1) / 2, color: sliceColor(s, i), p: pct(v, sum) };
  });

  // Nhãn ngoài: chia trái / phải theo góc giữa, sắp theo y rồi đẩy cách nhau tối thiểu (không chồng chữ)
  const pt = (a: number, rad: number) => [cx + rad * Math.sin(a), cy - rad * Math.cos(a)] as const;
  const placed = arcs.map((a) => {
    const [ex, ey] = pt(a.mid, R + 6);
    return { ...a, right: Math.sin(a.mid) >= 0, ex, ey, ly: ey };
  });
  for (const side of [true, false]) {
    const group = placed.filter((p) => p.right === side).sort((a, b) => a.ly - b.ly);
    const minGap = 38;
    for (let i = 1; i < group.length; i++) if (group[i]!.ly - group[i - 1]!.ly < minGap) group[i]!.ly = group[i - 1]!.ly + minGap;
    const overflow = group.length ? group[group.length - 1]!.ly - (H - 22) : 0;
    if (overflow > 0) for (const g of group) g.ly -= overflow;
    for (let i = group.length - 2; i >= 0; i--) if (group[i + 1]!.ly - group[i]!.ly < minGap) group[i]!.ly = group[i + 1]!.ly - minGap;
    for (const g of group) g.ly = Math.max(20, g.ly);
  }

  const path = (a0: number, a1: number) => {
    const span = a1 - a0;
    if (span >= Math.PI * 2 - 1e-6) {
      // một lát duy nhất: vẽ vòng đầy bằng hai nửa
      return `M ${cx} ${cy - R} A ${R} ${R} 0 1 1 ${cx} ${cy + R} A ${R} ${R} 0 1 1 ${cx} ${cy - R} M ${cx} ${cy - r} A ${r} ${r} 0 1 0 ${cx} ${cy + r} A ${r} ${r} 0 1 0 ${cx} ${cy - r} Z`;
    }
    const large = span > Math.PI ? 1 : 0;
    const [x0, y0] = pt(a0, R);
    const [x1, y1] = pt(a1, R);
    const [x2, y2] = pt(a1, r);
    const [x3, y3] = pt(a0, r);
    return `M ${x0} ${y0} A ${R} ${R} 0 ${large} 1 ${x1} ${y1} L ${x2} ${y2} A ${r} ${r} 0 ${large} 0 ${x3} ${y3} Z`;
  };
  const trim = (n: string) => (n.length > 15 ? n.slice(0, 14) + "…" : n);
  const full = (v: string) => formatMoney(v, cur);
  const label = (a: (typeof arcs)[number]) => `${a.s.name}: ${full(a.s.amount)}, ${pctText(a.p)} tổng chi — mở danh sách`;

  return (
    <figure className="flex flex-col gap-3">
      <svg viewBox={`0 0 ${W} ${H}`} className="mx-auto hidden w-full max-w-[480px] sm:block" role="group" aria-label="Cơ cấu chi theo danh mục">
        {placed.map((a) => {
          const lx = a.right ? cx + R + 22 : cx - R - 22;
          return (
            <g key={a.s.categoryId ?? a.s.kind} role="button" tabIndex={0} aria-label={label(a)} className="chart-hit cursor-pointer" onClick={() => onSelect(a.s)} onKeyDown={keyActivate(() => onSelect(a.s))}>
              <title>{label(a)}</title>
              <path d={path(a.a0, a.a1)} fill={a.color} stroke="var(--surface)" strokeWidth={2} className="chart-slice" />
              <polyline points={`${a.ex},${a.ey} ${a.right ? lx - 8 : lx + 8},${a.ly} ${lx},${a.ly}`} fill="none" stroke="var(--muted)" strokeWidth={1} opacity={0.6} />
              <text x={a.right ? lx + 4 : lx - 4} y={a.ly - 3} textAnchor={a.right ? "start" : "end"} fontSize={12.5} fill="var(--text)" fontWeight={500}>
                {trim(a.s.name)}
              </text>
              <text x={a.right ? lx + 4 : lx - 4} y={a.ly + 13} textAnchor={a.right ? "start" : "end"} fontSize={11.5} fill="var(--muted)" className="tabular-nums">
                {formatCompact(a.s.amount, cur)} · {pctText(a.p)}
              </text>
            </g>
          );
        })}
        <text x={cx} y={cy - 5} textAnchor="middle" fontSize={11.5} fill="var(--muted)">
          Tổng chi
        </text>
        <text x={cx} y={cy + 13} textAnchor="middle" fontSize={13.5} fontWeight={600} fill="var(--text)" className="tabular-nums">
          {formatCompact(total, cur)}
        </text>
      </svg>

      {/* Chú giải: bấm để mở danh mục; trên điện thoại thay cho vòng tròn (thanh ngang, số ở cuối) */}
      <ul className="flex flex-col gap-1" aria-label="Chú giải cơ cấu chi">
        <li className="flex justify-between px-1 text-xs text-muted sm:hidden">
          <span>Tổng chi</span>
          <span className="money font-medium text-[var(--text)]">{full(total)}</span>
        </li>
        {arcs.map((a) => (
          <li key={a.s.categoryId ?? a.s.kind}>
            <button type="button" onClick={() => onSelect(a.s)} className="flex min-h-11 w-full items-center gap-2 rounded-lg px-1 text-left text-sm hover:bg-black/5 dark:hover:bg-white/5">
              <span className="size-3 shrink-0 rounded-sm" style={{ background: a.color }} aria-hidden />
              <span className="min-w-0 flex-1">
                <span className="flex items-baseline justify-between gap-2">
                  <span className="truncate">{a.s.name}</span>
                  <span className="money shrink-0 font-medium">
                    {full(a.s.amount)} <span className="text-xs font-normal text-muted">· {pctText(a.p)}</span>
                  </span>
                </span>
                <span className="mt-1 block h-1.5 rounded-full surface-2 sm:hidden">
                  <span className="chart-bar block h-1.5 rounded-full" style={{ width: `${Math.max(1, a.p)}%`, background: a.color }} />
                </span>
              </span>
            </button>
          </li>
        ))}
      </ul>
    </figure>
  );
}

function Legend({ color, label }: { color: string; label: string }) {
  return (
    <span className="inline-flex items-center gap-1.5">
      <span className="size-2.5 rounded-sm" style={{ background: color }} aria-hidden />
      {label}
    </span>
  );
}

/** Bảng số liệu thay thế cho biểu đồ (đọc màn hình / không nhìn được màu). */
export function DataTable({ caption, headers, rows }: { caption: string; headers: string[]; rows: string[][] }) {
  return (
    <details className="text-sm">
      <summary className="cursor-pointer text-xs text-muted hover:text-[var(--text)]">Xem bảng số liệu</summary>
      <div className="mt-2 overflow-x-auto">
        <table className="w-full text-xs">
          <caption className="sr-only">{caption}</caption>
          <thead>
            <tr className="text-left text-muted">
              {headers.map((h, i) => (
                <th key={h} className={`px-2 py-1 font-medium ${i ? "text-right" : ""}`}>
                  {h}
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {rows.map((r) => (
              <tr key={r[0]} className="border-t border-soft">
                {r.map((c, i) => (
                  <td key={i} className={`px-2 py-1 ${i ? "money" : ""}`}>
                    {c}
                  </td>
                ))}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </details>
  );
}
