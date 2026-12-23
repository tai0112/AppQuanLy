import { describe, expect, it } from "vitest";
import { csvCell, toCsv } from "@/lib/csv";
import { bottomNav, buildNav } from "@/lib/perms";
import { ALL_TIME, filtersFromSearch, filtersToSearch, isFiltered } from "@/lib/txn-filters";
import { remainingRatio, weekLabel } from "@/features/finance/analysis-view";

describe("CSV export", () => {
  it("quotes every cell and guards formula injection", () => {
    expect(csvCell("Ăn uống")).toBe('"Ăn uống"');
    expect(csvCell('a "b"')).toBe('"a ""b"""');
    for (const s of ["=1+1", "+cmd", "-2", "@SUM(A1)", "\tx", "\rx"]) expect(csvCell(s).startsWith(`"'`)).toBe(true);
    expect(csvCell(null)).toBe('""');
    expect(csvCell(-85000)).toBe(`"'-85000"`);
  });
  it("adds UTF-8 BOM and CRLF rows", () => {
    const s = toCsv([["Ngày", "Số tiền"], ["2026-12-01", "100"]]);
    expect(s.charCodeAt(0)).toBe(0xfeff);
    expect(s.slice(1)).toBe('"Ngày","Số tiền"\r\n"2026-12-01","100"');
  });
});

describe("analysis helpers", () => {
  it("labels 7-day buckets, including month/year crossing", () => {
    expect(weekLabel("2026-12-01", "2026-12-07")).toBe("Ngày 1 – 7");
    expect(weekLabel("2026-12-29", "2027-01-04")).toBe("29/12 – 4/1");
    expect(weekLabel("2027-01-12", "2027-01-14", true)).toBe("12/1 – 14/1");
  });
  it("remaining ratio = (thu − chi) / thu; no income → null", () => {
    expect(remainingRatio({ income: "18500000", expense: "10200000" })).toBeCloseTo(44.86, 2);
    expect(remainingRatio({ income: "1000", expense: "1500" })).toBeCloseTo(-50);
    expect(remainingRatio({ income: "0", expense: "520000" })).toBeNull();
  });
});

describe("transfer-free list filter (Còn lại)", () => {
  it("roundtrips nt=1 and counts as filtered", () => {
    const f = { ...ALL_TIME, noTransfers: true as const };
    const sp = filtersToSearch(f);
    expect(sp.get("nt")).toBe("1");
    expect(filtersFromSearch(sp, ALL_TIME.period).noTransfers).toBe(true);
    expect(isFiltered({ ...ALL_TIME, noTransfers: true })).toBe(true);
    expect(filtersFromSearch(new URLSearchParams(), ALL_TIME.period).noTransfers).toBeUndefined();
  });
});

describe("V4 navigation by permission", () => {
  const personal = ["TAI_CHINH.GIAO_DICH", "TAI_CHINH.TAI_KHOAN", "TAI_CHINH.DANH_MUC"];
  // 578a499: Lịch sử truy cập chỉ dành cho quản trị ⇒ người dùng cá nhân không còn nhóm Quản trị
  it("personal user: Tài chính only (access history is admin-only)", () => {
    const g = buildNav(personal);
    expect(g.map((x) => x.key)).toEqual(["finance"]);
    expect(g[0]!.items.map((i) => i.href)).toEqual(["/app", "/app/transactions", "/app/analysis", "/app/accounts", "/app/categories"]);
    expect(g.flatMap((x) => x.items).map((i) => i.href)).not.toContain("/app/history");
  });
  it("hides items without permission; no empty groups", () => {
    const g = buildNav(["TAI_CHINH.GIAO_DICH"]);
    expect(g[0]!.items.map((i) => i.href)).not.toContain("/app/accounts");
    expect(buildNav([])).toEqual([]);
    expect(bottomNav([])).toEqual([]);
  });
  it("admin viewer gets Thu chi người dùng; plan group only when pages are provided", () => {
    const g = buildNav([...personal, "QUAN_TRI.DU_LIEU_GIAO_DICH_XEM", "QUAN_TRI.NHAT_KY"]);
    const admin = g.find((x) => x.key === "admin")!;
    expect(admin.items.map((i) => i.href)).toEqual(["/admin/finance", "/app/history"]);
    expect(admin.more!.map((i) => i.href)).toContain("/admin/logs");
    expect(g.some((x) => x.key === "plan")).toBe(false);
    const withPlan = buildNav(personal, [{ href: "/app/budgets", label: "Ngân sách", icon: "target", codes: ["TAI_CHINH.GIAO_DICH"] }]);
    expect(withPlan.map((x) => x.key)).toEqual(["finance", "plan"]);
  });
  it("bottom nav: Trang chủ, Giao dịch, Phân tích, Tài khoản by permission", () => {
    expect(bottomNav(personal).map((i) => i.short ?? i.label)).toEqual(["Trang chủ", "Giao dịch", "Phân tích", "Tài khoản"]);
    expect(bottomNav(["TAI_CHINH.GIAO_DICH"]).map((i) => i.label)).toEqual(["Tổng quan", "Giao dịch", "Phân tích"]);
  });
});

describe("BFF: finance/breakdown", () => {
  it("personal and admin routes are allowlisted with range-only query; admin needs access header", async () => {
    const { filterQuery, matchRoute, P } = await import("@/server/lintin/routes");
    const U = "0190b2f4-1b2c-7d3e-8f40-123456789abc";
    const me = matchRoute("GET", ["me", "finance", "breakdown"])!;
    expect(me.route.perms).toEqual([P.giaoDich]);
    const q = filterQuery(me.route, new URLSearchParams({ from: "2026-12-01T00:00:00+07:00", toExclusive: "2027-01-01T00:00:00+07:00", tz: "Asia/Ho_Chi_Minh", userId: U }));
    expect(q.has("userId")).toBe(false);
    expect(q.get("from")).toBeTruthy();
    const adm = matchRoute("GET", ["admin", "data", "users", U, "finance", "breakdown"])!;
    expect(adm.route.accessHeader).toBe(true);
    expect(adm.route.perms).toEqual([P.duLieuXem]);
    expect(matchRoute("POST", ["me", "finance", "breakdown"])).toBeNull();
  });
});
