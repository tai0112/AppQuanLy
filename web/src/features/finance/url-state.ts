"use client";

import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { currentPeriodKey, isPeriodKey } from "@/lib/period";
import { filtersFromSearch, filtersToSearch, type PeriodSel, type TxnFilters } from "@/lib/txn-filters";

/** Kỳ "YYYY-MM" lưu trên URL (?m=) để quay lại vẫn đúng kỳ. */
export function useUrlPeriod(startDay: number): [string, (m: string) => void] {
  const sp = useSearchParams();
  const router = useRouter();
  const path = usePathname();
  const m = sp.get("m");
  const value = isPeriodKey(m) ? m : currentPeriodKey(startDay);
  return [value, (next) => router.replace(`${path}?m=${next}`, { scroll: false })];
}

/** Bộ lọc lịch sử thu chi trên URL (không gồm từ khoá tìm kiếm). */
export function useUrlFilters(fallback: PeriodSel): [TxnFilters, (f: TxnFilters) => void] {
  const sp = useSearchParams();
  const router = useRouter();
  const path = usePathname();
  const back = sp.get("back") === "1" ? "&back=1" : "";
  return [filtersFromSearch(new URLSearchParams(sp.toString()), fallback), (f) => router.replace(`${path}?${filtersToSearch(f).toString()}${back}`, { scroll: false })];
}

export const transactionsHref = (f: TxnFilters, back = false) => `/app/transactions?${filtersToSearch(f).toString()}${back ? "&back=1" : ""}`;
