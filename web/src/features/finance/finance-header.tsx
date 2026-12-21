"use client";

import type { ReactNode } from "react";
import { Icon } from "@/components/shell/icons";
import { MaskToggle, PageHeader, ToolIcon } from "@/components/shell/shell";
import { ThemeTrigger } from "@/components/theme/theme-picker";
import { currentPeriodKey, periodOf, shiftKey } from "@/lib/period";

/** Chọn kỳ dạng danh sách như mẫu V4 ("Tháng 12 / 2026"); kỳ bắt đầu khác ngày 1 hiện khoảng ngày. Kỳ đang xem luôn có trong danh sách. */
export function PeriodSelect({ value, startDay, onChange, count = 24 }: { value: string; startDay: number; onChange: (k: string) => void; count?: number }) {
  const now = currentPeriodKey(startDay);
  const keys = Array.from({ length: count }, (_, i) => shiftKey(now, -i));
  if (!keys.includes(value)) keys.push(value);
  keys.sort().reverse();
  const label = (k: string) => {
    const p = periodOf(k, startDay);
    return startDay === 1 ? `Tháng ${Number(k.slice(5))} / ${k.slice(0, 4)}` : p.label;
  };
  return (
    <select aria-label="Kỳ báo cáo" className="v4-select" value={value} onChange={(e) => onChange(e.target.value)} data-testid="period-select">
      {keys.map((k) => (
        <option key={k} value={k}>
          {label(k)}
        </option>
      ))}
    </select>
  );
}

/**
 * Thanh trên của màn tài chính: tiêu đề + người đang xem (cá nhân) hoặc hàng công cụ gọn (trong trang quản trị đã có thanh người đang xem).
 * Công cụ theo mẫu: kỳ, tìm kiếm, ẩn số, giao diện, nút thêm (khi được phép).
 */
export function FinanceHeader({
  title,
  subtitle,
  period,
  onSearch,
  onAdd,
  addDisabled,
  extra,
  mask = true,
}: {
  title?: string;
  subtitle?: ReactNode;
  period?: ReactNode;
  onSearch?: () => void;
  onAdd?: () => void;
  addDisabled?: boolean;
  extra?: ReactNode;
  mask?: boolean;
}) {
  const tools = (
    <>
      {period}
      {extra}
      {onSearch && <ToolIcon icon="search" label="Tìm giao dịch" onClick={onSearch} />}
      {mask && <MaskToggle />}
    </>
  );
  const add = onAdd && (
    <button type="button" className="v4-btn v4-btn-primary" onClick={onAdd} disabled={addDisabled} data-testid="add-transaction">
      <Icon name="plus" />
      <span>Thêm giao dịch</span>
    </button>
  );
  if (title) return <PageHeader title={title} subtitle={subtitle} actions={tools} primary={add} />;
  return (
    <div className="v4-tools mb-[19px]" role="toolbar" aria-label="Công cụ">
      {tools}
      <ThemeTrigger compact />
      {add}
    </div>
  );
}
