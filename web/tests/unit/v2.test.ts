import { describe, expect, it } from "vitest";
import { checkBody, filterQuery, matchRoute, P } from "@/server/lintin/routes";
import { ALL_TIME, decodePeriod, encodePeriod, filtersFromSearch, filtersToSearch, isFiltered, resolvePeriod, type TxnFilters } from "@/lib/txn-filters";
import { formatCompact } from "@/lib/format";

const U = "0190b2f4-1b2c-7d3e-8f40-123456789abc";
const T = "0190b2f4-1b2c-7d3e-8f40-abcdefabcdef";
const A = "0190b2f4-1b2c-7d3e-8f40-000000000001";
const VND = { code: "VND", symbol: "₫", decimals: 0, symbolBefore: false };

describe("bộ lọc lịch sử thu chi", () => {
  it("mã hoá / giải mã kỳ: tất cả, tháng, năm, khoảng ngày; giá trị lạ bị bỏ", () => {
    for (const p of [{ kind: "all" }, { kind: "month", key: "2026-11" }, { kind: "year", year: 2025 }, { kind: "range", from: "2026-01-05", to: "2026-02-10" }] as const)
      expect(decodePeriod(encodePeriod(p))).toEqual(p);
    expect(decodePeriod("2026-13")).toBeNull();
    expect(decodePeriod("2026-02-10_2026-01-05")).toBeNull(); // từ > đến
    expect(decodePeriod("<script>")).toBeNull();
    expect(decodePeriod("1999")).toBeNull();
  });
  it("URL ↔ bộ lọc giữ nguyên, bỏ ID không phải UUID, nhận tham số cũ m=", () => {
    const f: TxnFilters = { period: { kind: "month", key: "2026-10" }, type: 1, accountId: A, categoryId: T, group: "other", hasImages: true };
    expect(filtersFromSearch(filtersToSearch(f), { kind: "all" })).toEqual(f);
    const bad = filtersFromSearch(new URLSearchParams("p=all&account=x&category=../&group=evil&type=9"), { kind: "all" });
    expect(bad).toEqual({ period: { kind: "all" }, type: undefined, accountId: undefined, categoryId: undefined, group: undefined, hasImages: undefined });
    expect(filtersFromSearch(new URLSearchParams("m=2026-03"), { kind: "all" }).period).toEqual({ kind: "month", key: "2026-03" });
    expect(filtersFromSearch(new URLSearchParams(""), { kind: "month", key: "2026-12" }).period).toEqual({ kind: "month", key: "2026-12" });
  });
  it("tất cả thời gian: không gán khoảng ngày giả", () => {
    const r = resolvePeriod({ kind: "all" }, 15);
    expect(r.allTime).toBe(true);
    expect(r.from).toBeUndefined();
    expect(r.to).toBeUndefined();
    expect(isFiltered(ALL_TIME)).toBe(false);
    expect(isFiltered({ period: { kind: "all" }, hasImages: true })).toBe(true);
  });
  it("tháng / năm theo ngày bắt đầu kỳ; khoảng ngày gồm trọn ngày cuối", () => {
    const m = resolvePeriod({ kind: "month", key: "2026-11" }, 15);
    expect(m.from).toEqual(new Date(2026, 10, 15));
    expect(m.to).toEqual(new Date(2026, 11, 15));
    const y = resolvePeriod({ kind: "year", year: 2026 }, 15);
    expect(y.from).toEqual(new Date(2026, 0, 15));
    expect(y.to).toEqual(new Date(2027, 0, 15));
    const r = resolvePeriod({ kind: "range", from: "2026-01-05", to: "2026-01-31" }, 1);
    expect(r.from).toEqual(new Date(2026, 0, 5));
    expect(r.to).toEqual(new Date(2026, 1, 1));
  });
});

describe("số gọn trên biểu đồ (có đơn vị)", () => {
  it("tỷ / triệu / nghìn", () => {
    expect(formatCompact("1250000000", VND)).toBe("1,25 tỷ ₫");
    expect(formatCompact("12345678", VND)).toBe("12,3 tr ₫");
    expect(formatCompact("450000", VND)).toBe("450 k ₫");
    expect(formatCompact("999", VND)).toBe("999 ₫");
    expect(formatCompact("-2000000", VND)).toBe("−2 tr ₫");
    expect(formatCompact("0", VND)).toBe("0 ₫");
  });
});

describe("route BFF web V2", () => {
  it("toàn bộ lịch sử, có ảnh, nhóm danh mục đi qua bộ lọc query; tham số lạ bị bỏ", () => {
    const r = matchRoute("GET", ["admin", "data", "users", U, "transactions"])!.route;
    const q = filterQuery(r, new URLSearchParams("allTime=true&hasImages=true&categoryGroup=other&ownerId=x"));
    expect(q.get("allTime")).toBe("true");
    expect(q.get("hasImages")).toBe("true");
    expect(q.get("categoryGroup")).toBe("other");
    expect(q.get("ownerId")).toBeNull();
  });
  it("xu hướng cho cả hai phạm vi", () => {
    expect(matchRoute("GET", ["me", "finance", "trends"])?.route.query).toEqual(["end", "count", "tz"]);
    expect(matchRoute("GET", ["admin", "data", "users", U, "finance", "trends"])?.route.accessHeader).toBe(true);
  });
  it("ảnh: nhị phân, cần quyền ảnh riêng ở phạm vi quản trị, id ảnh phải là UUID", () => {
    const me = matchRoute("GET", ["me", "transactions", T, "images", A])!;
    expect(me.route.binary).toBe(true);
    expect(me.params).toEqual({ id: T, attachmentId: A });
    const ad = matchRoute("GET", ["admin", "data", "users", U, "transactions", T, "images", A])!;
    expect(ad.route.binary).toBe(true);
    expect(ad.route.perms).toEqual([P.duLieuAnh]);
    expect(ad.route.accessHeader).toBe(true);
    expect(matchRoute("GET", ["admin", "data", "users", U, "transactions", T, "images", "../x"])).toBeNull();
    expect(matchRoute("GET", ["me", "transactions", T, "images"])?.route.binary).toBeFalsy();
  });
  it("quản trị thêm / xoá: quyền riêng, lý do trong body (không trên URL), không nhận trường lạ", () => {
    const post = matchRoute("POST", ["admin", "data", "users", U, "transactions"])!.route;
    expect(post.perms).toEqual([P.duLieuTao]);
    expect(checkBody(post, { id: T, type: 1, amount: "1", accountId: A, categoryId: A, occurredAt: "x", note: null, reason: "abcde" }).ok).toBe(true);
    expect(checkBody(post, { id: T, userId: U }).ok).toBe(false);
    const del = matchRoute("DELETE", ["admin", "data", "users", U, "transactions", T])!.route;
    expect(del.perms).toEqual([P.duLieuXoa]);
    expect(del.query).toBeUndefined();
    expect(checkBody(del, { version: "1", reason: "Người dùng yêu cầu" }).ok).toBe(true);
    expect(checkBody(del, { version: "1", ownerId: U }).ok).toBe(false);
    // xoá cá nhân giữ hợp đồng cũ (version trên query, không body)
    const meDel = matchRoute("DELETE", ["me", "transactions", T])!.route;
    expect(meDel.query).toEqual(["version"]);
    expect(checkBody(meDel, { reason: "x" }).ok).toBe(false);
  });
});
