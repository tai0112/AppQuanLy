import { describe, expect, it } from "vitest";
import { buildNav, PERSONAL_CODES, personalHome, planNav } from "@/lib/perms";
import { budgetAt, budgetFilter, budgetTitle, isOverBudget, sortBudgets, type BudgetOverview, type BudgetUsage } from "@/features/finance/plan";
import { budgetBars, budgetHBar } from "@/features/finance/budgets-view";
import { filtersToSearch } from "@/lib/txn-filters";

const U = "0190b2f4-1b2c-7d3e-8f40-123456789abc";
const C = "0190b2f4-1b2c-7d3e-8f40-cccccccccccc";

const usage = (over: Partial<BudgetUsage>): BudgetUsage => ({
  id: U,
  name: "Ăn uống",
  scope: 2,
  refId: C,
  refName: "Ăn uống",
  period: 3,
  currencyCode: "VND",
  limit: "500000",
  spent: "600000",
  remaining: "-100000",
  ratio: 120,
  over: true,
  warning: true,
  warnPercent: 80,
  isActive: true,
  from: "2026-11-30T17:00:00Z",
  toExclusive: "2026-12-31T17:00:00Z",
  firstDay: "2026-12-01",
  lastDay: "2026-12-31",
  periodKey: "2026-12",
  count: 3,
  missingCount: 0,
  missingPairs: [],
  version: "1",
  revision: 1,
  ...over,
});

describe("Kế hoạch: mốc tính định mức theo kỳ đang xem", () => {
  const now = new Date(2026, 11, 21, 9, 30);
  it("kỳ hiện tại → bây giờ; kỳ đã qua → cuối kỳ; kỳ tương lai → đầu kỳ (ngày bắt đầu kỳ 15)", () => {
    expect(budgetAt("2026-12", 1, now)).toBe(now);
    expect(budgetAt("2026-11", 1, now)).toEqual(new Date(new Date(2026, 11, 1).getTime() - 1));
    expect(budgetAt("2027-01", 1, now)).toEqual(new Date(2027, 0, 1));
    expect(budgetAt("2026-12", 15, now)).toBe(now);
    expect(budgetAt("2026-11", 15, now)).toEqual(new Date(new Date(2026, 11, 15).getTime() - 1));
  });
});

describe("Kế hoạch: danh sách khoản chi của một hạn mức", () => {
  it("định mức tháng → kỳ + Chi + danh mục; tuần → khoảng ngày + nguồn tiền; tổng → chỉ Chi", () => {
    expect(budgetFilter(usage({}))).toEqual({ period: { kind: "month", key: "2026-12" }, type: 1, categoryId: C, accountId: undefined, budget: true });
    const week = budgetFilter(usage({ scope: 3, refId: U, period: 2, periodKey: null, firstDay: "2026-12-21", lastDay: "2026-12-27" }));
    expect(week).toEqual({ period: { kind: "range", from: "2026-12-21", to: "2026-12-27" }, type: 1, categoryId: undefined, accountId: U, budget: true });
    expect(filtersToSearch(week).toString()).toBe(`p=2026-12-21_2026-12-27&type=1&account=${U}&bud=1`);
    const total = budgetFilter(usage({ scope: 1, refId: null, period: 4, periodKey: null, firstDay: "2026-01-01", lastDay: "2026-12-31" }));
    expect(total).toEqual({ period: { kind: "range", from: "2026-01-01", to: "2026-12-31" }, type: 1, categoryId: undefined, accountId: undefined, budget: true });
  });
  it("tên hiển thị + thứ tự: vượt trước, rồi tỷ lệ giảm dần", () => {
    expect(budgetTitle(usage({ name: "Ăn ngoài", refName: "Ăn uống" }))).toBe("Ăn ngoài · Ăn uống");
    expect(budgetTitle(usage({ scope: 1, refName: null, name: "Tổng" }))).toBe("Tổng");
    const a = usage({ id: "a", over: false, ratio: 90 });
    const b = usage({ id: "b", over: true, ratio: 120 });
    const c = usage({ id: "c", over: false, ratio: null });
    expect(sortBudgets([c, a, b]).map((x) => x.id)).toEqual(["b", "a", "c"]);
  });
});

describe("Kế hoạch: thanh mức sử dụng ngân sách", () => {
  const o: BudgetOverview = {
    at: "",
    periodKey: "2026-12",
    from: "",
    toExclusive: "",
    baseCurrency: "VND",
    monthStartDay: 1,
    budgets: [usage({}), usage({ id: "off", isActive: false })],
    unbudgeted: [
      { categoryId: U, name: "Di chuyển", spent: "120000", count: 1 },
      { categoryId: null, name: "Chưa phân loại", spent: "30000", count: 1 },
    ],
    headline: null,
    topExpenses: [],
    missingRateCurrencies: [],
    categories: [],
    accounts: [],
    computedAt: "",
  };
  it("định mức đang bật trước, nhóm chưa có hạn mức sau (mở đúng danh mục / chưa phân loại của kỳ)", () => {
    const bars = budgetBars(o, "2026-12");
    expect(bars.map((b) => b.key)).toEqual([U, `none-${U}`, "none-uncategorized"]);
    expect(bars[1]!.limit).toBeNull();
    expect(bars[2]!.filter).toEqual({ period: { kind: "month", key: "2026-12" }, type: 1, group: "uncategorized" });
  });
  it("vượt 100% → đỏ, số đầy đủ không cần rê chuột; ẩn số che tiền, % và hình", () => {
    const opened: unknown[] = [];
    const [first, none] = budgetBars(o, "2026-12");
    const bar = budgetHBar(first!, 0, false, undefined, (f) => opened.push(f));
    expect(bar.valueText).toBe("120%");
    expect(bar.danger).toBe(true);
    expect(bar.percent).toBe(120);
    expect(bar.sub).toBe("600.000 ₫ / 500.000 ₫ · Vượt 100.000 ₫");
    bar.onSelect!();
    expect(opened).toEqual([first!.filter]);
    const masked = budgetHBar(first!, 0, true, undefined, () => undefined);
    expect(masked.valueText).not.toContain("%");
    expect(String(masked.sub)).not.toMatch(/\d/);
    expect(budgetHBar(none!, 1, false, undefined, () => undefined).valueText).toBe("Chưa có hạn mức");
  });
});

describe("Kế hoạch: điều hướng theo quyền", () => {
  it("nhóm Kế hoạch chỉ hiện mục có quyền; thiếu cả hai quyền → ẩn nhóm", () => {
    expect(PERSONAL_CODES).toEqual(expect.arrayContaining(["TAI_CHINH.DINH_MUC", "TAI_CHINH.HU_TIET_KIEM"]));
    const both = buildNav(["TAI_CHINH.GIAO_DICH", "TAI_CHINH.DINH_MUC", "TAI_CHINH.HU_TIET_KIEM"]);
    expect(both.map((g) => g.key)).toEqual(["finance", "plan"]); // 578a499: không có quyền quản trị ⇒ không có nhóm Quản trị
    expect(both[1]!.items.map((i) => i.href)).toEqual(planNav.map((i) => i.href));
    const onlyJars = buildNav(["TAI_CHINH.GIAO_DICH", "TAI_CHINH.HU_TIET_KIEM"]);
    expect(onlyJars.find((g) => g.key === "plan")!.items.map((i) => i.label)).toEqual(["Hũ tiết kiệm"]);
    expect(buildNav(["TAI_CHINH.GIAO_DICH"]).some((g) => g.key === "plan")).toBe(false);
    // Quyền xem dữ liệu người dùng KHÔNG mở nhóm Kế hoạch cá nhân
    expect(buildNav(["QUAN_TRI.DU_LIEU_GIAO_DICH_XEM", "QUAN_TRI.DU_LIEU_NGAN_SACH_XEM"]).some((g) => g.key === "plan")).toBe(false);
  });
});

describe("BFF: Kế hoạch", () => {
  it("cá nhân theo quyền định mức / hũ; không có trường số dư hũ; quản trị chỉ đọc với quyền riêng + phiên", async () => {
    const { checkBody, matchRoute, P } = await import("@/server/lintin/routes");
    expect(matchRoute("GET", ["me", "finance", "budgets"])!.route.perms).toEqual([P.dinhMuc]);
    expect(matchRoute("GET", ["me", "jars"])!.route.perms).toEqual([P.huTietKiem]);
    const move = matchRoute("POST", ["me", "jars", U, "moves"])!;
    expect(move.route.perms).toEqual([P.huTietKiem]);
    expect(checkBody(move.route, { id: U, kind: "deposit", amount: "1", accountId: U, note: null }).ok).toBe(true);
    expect(checkBody(move.route, { id: U, kind: "deposit", amount: "1", accountId: U, ownerId: U })).toEqual({ ok: false, field: "ownerId" });
    const upd = matchRoute("PATCH", ["me", "jars", U])!;
    expect(checkBody(upd.route, { version: "1", name: "x", targetAmount: "1", balance: "999" })).toEqual({ ok: false, field: "balance" });
    expect(matchRoute("DELETE", ["me", "jars", U])).toBeNull();

    const adm = matchRoute("GET", ["admin", "data", "users", U, "finance", "budgets"])!;
    expect(adm.route.perms).toEqual([P.duLieuNganSach]);
    expect(adm.route.accessHeader).toBe(true);
    const jars = matchRoute("GET", ["admin", "data", "users", U, "jars", U, "ledger"])!;
    expect(jars.route.perms).toEqual([P.duLieuHu]);
    expect(jars.route.accessHeader).toBe(true);
    // Không có đường ghi Kế hoạch cho quản trị
    for (const m of ["POST", "PATCH", "PUT", "DELETE"]) {
      expect(matchRoute(m, ["admin", "data", "users", U, "jars"])).toBeNull();
      expect(matchRoute(m, ["admin", "data", "users", U, "jars", U, "moves"])).toBeNull();
      expect(matchRoute(m, ["admin", "data", "users", U, "budgets"])).toBeNull();
    }
  });
});

describe("Kế hoạch (đợt D): ngưỡng vượt khớp ứng dụng", () => {
  it("đạt đúng 100% đã là vượt (Flutter: pct >= 1 → 'Vượt'); hạn mức 0 / chưa có không bao giờ vượt", () => {
    expect(isOverBudget(500_000, 500_000)).toBe(true);
    expect(isOverBudget(499_999, 500_000)).toBe(false);
    expect(isOverBudget(600_000, 500_000)).toBe(true);
    expect(isOverBudget(10, 0)).toBe(false);
    expect(isOverBudget(10, null)).toBe(false);
  });
  it("thanh định mức ở đúng 100%: đỏ, ghi 'Vượt 0 ₫' như app, sắp trước định mức 99%", () => {
    const at100: BudgetUsage = usage({ id: "x", spent: "500000", limit: "500000", remaining: "0", ratio: 100, over: true });
    const bars = budgetBars({ ...{ at: "", periodKey: "2026-12", from: "", toExclusive: "", baseCurrency: "VND", monthStartDay: 1 }, budgets: [usage({ id: "y", spent: "495000", ratio: 99, over: false }), at100], unbudgeted: [], headline: null, topExpenses: [], missingRateCurrencies: [], categories: [], accounts: [], computedAt: "" }, "2026-12");
    expect(bars.map((b) => b.key)).toEqual(["x", "y"]);
    const bar = budgetHBar(bars[0]!, 0, false, undefined, () => undefined);
    expect(bar.danger).toBe(true);
    expect(bar.valueText).toBe("100%");
    expect(bar.sub).toBe("500.000 ₫ / 500.000 ₫ · Vượt 0 ₫");
    expect(budgetHBar(bars[1]!, 1, false, undefined, () => undefined).danger).toBe(false);
  });
  it("không có quyền xem giao dịch → dòng chỉ đọc (không mở danh sách)", () => {
    const [b] = budgetBars({ at: "", periodKey: "2026-12", from: "", toExclusive: "", baseCurrency: "VND", monthStartDay: 1, budgets: [usage({})], unbudgeted: [], headline: null, topExpenses: [], missingRateCurrencies: [], categories: [], accounts: [], computedAt: "" }, "2026-12");
    expect(budgetHBar(b!, 0, false, undefined, undefined).onSelect).toBeUndefined();
  });
});

describe("BFF (đợt D): dữ liệu tra cứu Kế hoạch không cần quyền Giao dịch", () => {
  it("lookups của Ngân sách / Hũ theo quyền riêng; tab quản trị theo dữ liệu có sẵn", async () => {
    const { matchRoute, P } = await import("@/server/lintin/routes");
    expect(matchRoute("GET", ["me", "finance", "budgets", "lookups"])!.route.perms).toEqual([P.dinhMuc]);
    expect(matchRoute("GET", ["me", "jars", "lookups"])!.route.perms).toEqual([P.huTietKiem]);
    expect(matchRoute("GET", ["me", "finance", "lookups"])!.route.perms).toEqual([P.giaoDich]);
    const av = matchRoute("GET", ["admin", "data", "users", U, "finance", "availability"])!;
    expect(av.route.perms).toEqual([P.duLieuXem]);
    expect(av.route.accessHeader).toBe(true);
  });
});

describe("Cờ ghi cá nhân (WebData:PersonalWriteEnabled)", () => {
  it("máy chủ tắt ghi → phạm vi cá nhân chỉ đọc (ẩn thêm / sửa / xoá / Kế hoạch); quản trị luôn chỉ đọc Kế hoạch", async () => {
    const { canCreateIn, canEditIn, canDeleteIn, canWritePlanIn } = await import("@/features/finance/types");
    const me = { kind: "me" as const, userId: U };
    expect([canCreateIn(me), canEditIn(me), canDeleteIn(me), canWritePlanIn(me)]).toEqual([true, true, true, true]);
    const ro = { ...me, readOnly: true };
    expect([canCreateIn(ro), canEditIn(ro), canDeleteIn(ro), canWritePlanIn(ro)]).toEqual([false, false, false, false]);
    const adm = { kind: "admin" as const, ownerId: U, accessId: U, canEdit: true, canCreate: true, canDelete: false, canViewImages: false };
    expect([canCreateIn(adm), canEditIn(adm), canDeleteIn(adm), canWritePlanIn(adm)]).toEqual([true, true, false, false]);
  });
});

describe("Trang đầu cá nhân theo quyền", () => {
  it("có Giao dịch → Tổng quan; chỉ Định mức / Hũ → Ngân sách / Hũ (không vào Tổng quan cần quyền Giao dịch)", () => {
    expect(personalHome(["TAI_CHINH.GIAO_DICH", "TAI_CHINH.DINH_MUC"])).toBe("/app");
    expect(personalHome(["TAI_CHINH.DINH_MUC", "TAI_CHINH.HU_TIET_KIEM"])).toBe("/app/budgets");
    expect(personalHome(["TAI_CHINH.HU_TIET_KIEM"])).toBe("/app/jars");
    expect(personalHome(["TAI_CHINH.TAI_KHOAN"])).toBe("/app/accounts");
  });
});
