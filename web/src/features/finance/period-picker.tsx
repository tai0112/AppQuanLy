"use client";

import { currentPeriodKey, periodOf, shiftKey } from "@/lib/period";
import type { PeriodSel } from "@/lib/txn-filters";
import { Button } from "@/components/ui/button";

export function PeriodPicker({ value, startDay, onChange }: { value: string; startDay: number; onChange: (k: string) => void }) {
  const p = periodOf(value, startDay);
  return (
    <div className="flex items-center gap-1" role="group" aria-label="Chọn kỳ">
      <Button variant="ghost" size="sm" onClick={() => onChange(shiftKey(value, -1))} aria-label="Kỳ trước">
        ‹
      </Button>
      <input
        type="month"
        value={value}
        onChange={(e) => e.target.value && onChange(e.target.value)}
        className="rounded-xl border border-soft bg-[var(--surface)] px-2 py-1.5 text-sm"
        aria-label="Tháng"
      />
      <Button variant="ghost" size="sm" onClick={() => onChange(shiftKey(value, 1))} aria-label="Kỳ sau">
        ›
      </Button>
      <span className="ml-1 hidden text-sm text-muted sm:inline">{p.label}</span>
    </div>
  );
}

/** Bộ chọn phạm vi lịch sử: Tất cả thời gian / Tháng / Năm / Khoảng ngày. */
export function PeriodFilter({ value, startDay, onChange }: { value: PeriodSel; startDay: number; onChange: (p: PeriodSel) => void }) {
  const now = new Date();
  const today = `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, "0")}-${String(now.getDate()).padStart(2, "0")}`;
  const kinds: [PeriodSel["kind"], string][] = [
    ["all", "Tất cả"],
    ["month", "Tháng"],
    ["year", "Năm"],
    ["range", "Khoảng ngày"],
  ];
  const pick = (k: PeriodSel["kind"]) => {
    if (k === value.kind) return;
    if (k === "all") onChange({ kind: "all" });
    else if (k === "month") onChange({ kind: "month", key: currentPeriodKey(startDay) });
    else if (k === "year") onChange({ kind: "year", year: now.getFullYear() });
    else onChange({ kind: "range", from: `${today.slice(0, 8)}01`, to: today });
  };
  const input = "rounded-xl border border-soft bg-[var(--surface)] px-2 py-1.5 text-sm";
  return (
    <div className="flex flex-wrap items-center gap-2" role="group" aria-label="Phạm vi thời gian">
      <div className="flex rounded-xl surface-2 p-1 text-sm">
        {kinds.map(([k, label]) => (
          <button
            key={k}
            type="button"
            aria-pressed={value.kind === k}
            onClick={() => pick(k)}
            className={`min-h-9 rounded-lg px-3 transition-colors ${value.kind === k ? "surface font-medium shadow-sm" : "text-muted hover:text-[var(--text)]"}`}
          >
            {label}
          </button>
        ))}
      </div>
      {value.kind === "month" && <PeriodPicker value={value.key} startDay={startDay} onChange={(key) => onChange({ kind: "month", key })} />}
      {value.kind === "year" && (
        <div className="flex items-center gap-1">
          <Button variant="ghost" size="sm" onClick={() => onChange({ kind: "year", year: value.year - 1 })} aria-label="Năm trước">
            ‹
          </Button>
          <input
            type="number"
            min={2000}
            max={2100}
            value={value.year}
            onChange={(e) => {
              const y = Number(e.target.value);
              if (y >= 2000 && y <= 2100) onChange({ kind: "year", year: y });
            }}
            className={`${input} w-24`}
            aria-label="Năm"
          />
          <Button variant="ghost" size="sm" onClick={() => onChange({ kind: "year", year: value.year + 1 })} aria-label="Năm sau">
            ›
          </Button>
        </div>
      )}
      {value.kind === "range" && (
        <div className="flex flex-wrap items-center gap-1 text-sm">
          <input type="date" value={value.from} max={value.to} onChange={(e) => e.target.value && onChange({ ...value, from: e.target.value })} className={input} aria-label="Từ ngày" />
          <span className="text-muted">–</span>
          <input type="date" value={value.to} min={value.from} onChange={(e) => e.target.value && onChange({ ...value, to: e.target.value })} className={input} aria-label="Đến ngày" />
        </div>
      )}
    </div>
  );
}
