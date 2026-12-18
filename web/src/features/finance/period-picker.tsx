"use client";

import { periodOf, shiftKey } from "@/lib/period";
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
