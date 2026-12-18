import type { CurrencyInfo } from "@/lib/format";

export interface FinanceSettings {
  baseCurrency: string;
  monthStartDay: number;
}
export interface AccountLookup {
  id: string;
  name: string;
  type: number;
  currencyCode: string;
  icon?: string | null;
  color?: string | null;
  isArchived: boolean;
  includeInTotal: boolean;
  sortOrder: number;
}
export interface CategoryLookup {
  id: string;
  name: string;
  type: number;
  parentId?: string | null;
  icon?: string | null;
  color?: string | null;
  sortOrder: number;
}
export interface Lookups {
  settings: FinanceSettings;
  accounts: AccountLookup[];
  categories: CategoryLookup[];
  currencies: CurrencyInfo[];
}
export interface AccountBalance {
  id: string;
  name: string;
  type: number;
  currencyCode: string;
  openingBalance: string;
  balance: string;
  balanceInBase?: string | null;
  includeInTotal: boolean;
  isArchived: boolean;
  color?: string | null;
}
export interface Summary {
  from: string;
  toExclusive: string;
  baseCurrency: string;
  income: string;
  expense: string;
  net: string;
  transactionCount: number;
  totalBalance?: string | null;
  accounts?: AccountBalance[] | null;
  topExpenseCategories: { categoryId?: string | null; name: string; color?: string | null; amount: string }[];
  missingRateCurrencies: string[];
  computedAt: string;
}
export interface Txn {
  id: string;
  type: number;
  amount: string;
  currencyCode: string;
  accountId: string;
  accountName?: string | null;
  toAccountId?: string | null;
  toAccountName?: string | null;
  toAmount?: string | null;
  categoryId?: string | null;
  categoryName?: string | null;
  occurredAt: string;
  note?: string | null;
  version: string;
  revision: number;
  editable: boolean;
  lockedReason?: string | null;
  createdAt: string;
  updatedAt: string;
}
export interface TxnPage {
  items: Txn[];
  totalCount: number;
  page: number;
  pageSize: number;
  income: string;
  expense: string;
  baseCurrency: string;
  missingRateCurrencies: string[];
}

/** Phạm vi dữ liệu: của chính mình, hoặc của một người dùng (quản trị) qua phiên truy cập. */
export type FinanceScope = { kind: "me"; userId: string } | { kind: "admin"; ownerId: string; accessId: string; canEdit: boolean };

export const TYPE_LABEL: Record<number, string> = { 1: "Chi", 2: "Thu", 3: "Chuyển khoản" };
