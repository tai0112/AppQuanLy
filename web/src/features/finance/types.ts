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
  icon?: string | null;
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
  topExpenseCategories: ExpenseSlice[];
  categoryStats?: { categoryId: string; type: number; amount: string; count: number }[] | null;
  missingRateCurrencies: string[];
  computedAt: string;
}
/** Lát cơ cấu chi: danh mục gốc, "chưa phân loại" hoặc "Khác" (gộp nhóm ngoài top). Tổng các lát = tổng chi. */
export interface ExpenseSlice {
  categoryId?: string | null;
  name: string;
  color?: string | null;
  amount: string;
  kind: "category" | "uncategorized" | "other";
  count: number;
}
export interface TrendPoint {
  key: string;
  from: string;
  toExclusive: string;
  income: string;
  expense: string;
  net: string;
  count: number;
}
export interface Trends {
  baseCurrency: string;
  monthStartDay: number;
  points: TrendPoint[];
  missingRateCurrencies: string[];
  computedAt: string;
}
export interface WeekBucket {
  /** Ngày địa phương "YYYY-MM-DD" (gồm cả hai đầu). */
  firstDay: string;
  lastDay: string;
  from: string;
  toExclusive: string;
  income: string;
  expense: string;
  count: number;
}
export interface AccountFlow {
  accountId: string;
  name: string;
  type: number;
  icon?: string | null;
  color?: string | null;
  isArchived: boolean;
  includeInTotal: boolean;
  income: string;
  expense: string;
  count: number;
}
/** finance/breakdown: chi theo đoạn 7 ngày từ đầu kỳ + theo nguồn tiền (tổng hợp trên máy chủ, toàn bộ kỳ). */
export interface Breakdown {
  from: string;
  toExclusive: string;
  baseCurrency: string;
  income: string;
  expense: string;
  net: string;
  count: number;
  incomeCount: number;
  expenseCount: number;
  weeks: WeekBucket[];
  accounts: AccountFlow[];
  missingRateCurrencies: string[];
  computedAt: string;
}
export interface TxnImage {
  id: string;
  mimeType: string;
  size: number;
  sortOrder: number;
  caption?: string | null;
  available: boolean;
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
  /** null = không có quyền xem ảnh. */
  imageCount?: number | null;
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
  net: string;
  /** Số khoản thu / chi thiếu tỷ giá trong TOÀN BỘ kết quả (thu / chi ở trên cộng chúng theo số gốc như app). */
  missingRateCount?: number;
  /** Tổng chỉ gồm khoản quy đổi được (cùng quy tắc "Đã chi" của định mức). */
  incomeConverted?: string | null;
  expenseConverted?: string | null;
  /** Khoản thiếu tỷ giá trên trang này (gắn nhãn dòng). */
  missingRateIds?: string[] | null;
}

/** Phạm vi dữ liệu: của chính mình, hoặc của một người dùng (quản trị) qua phiên truy cập. */
export type FinanceScope =
  | { kind: "me"; userId: string; /** Máy chủ tắt ghi trên web (WebData:PersonalWriteEnabled = false) → ẩn nút thêm / sửa / xoá. */ readOnly?: boolean }
  | { kind: "admin"; ownerId: string; accessId: string; canEdit: boolean; canCreate: boolean; canDelete: boolean; canViewImages: boolean };

export const canCreateIn = (s: FinanceScope) => (s.kind === "me" ? !s.readOnly : s.canCreate);
export const canEditIn = (s: FinanceScope) => (s.kind === "me" ? !s.readOnly : s.canEdit);
export const canDeleteIn = (s: FinanceScope) => (s.kind === "me" ? !s.readOnly : s.canDelete);
/** Ghi Kế hoạch (định mức / hũ): chỉ cá nhân, khi máy chủ bật ghi trên web. Quản trị luôn chỉ đọc. */
export const canWritePlanIn = (s: FinanceScope) => s.kind === "me" && !s.readOnly;

export const TYPE_LABEL: Record<number, string> = { 1: "Chi", 2: "Thu", 3: "Chuyển khoản" };
