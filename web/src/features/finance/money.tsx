"use client";

import { currencyInfo, formatMoney, type CurrencyInfo } from "@/lib/format";

export function Money({ value, code, currencies, tone, sign, className = "" }: { value?: string | null; code: string; currencies?: CurrencyInfo[]; tone?: "income" | "expense" | "auto"; sign?: boolean; className?: string }) {
  const neg = value?.startsWith("-");
  const color = tone === "income" ? "text-income" : tone === "expense" ? "text-expense" : tone === "auto" ? (neg ? "text-expense" : "text-income") : "";
  return <span className={`money ${color} ${className}`}>{formatMoney(value, currencyInfo(code, currencies), { sign })}</span>;
}
