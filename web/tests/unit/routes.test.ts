import { describe, expect, it } from "vitest";
import { buildPath, checkBody, filterQuery, hasAnyPerm, matchRoute, P } from "@/server/lintin/routes";

const U = "0190b2f4-1b2c-7d3e-8f40-123456789abc";
const T = "0190b2f4-1b2c-7d3e-8f40-abcdefabcdef";

describe("danh sách route BFF", () => {
  it("chỉ khớp route có trong danh sách", () => {
    expect(matchRoute("GET", ["me", "transactions"])?.route.pattern).toBe("/me/transactions");
    expect(matchRoute("GET", ["sync", "pull"])).toBeNull();
    expect(matchRoute("POST", ["sync", "push"])).toBeNull();
    expect(matchRoute("DELETE", ["admin", "users", U])).toBeNull(); // xoá người dùng không mở
    expect(matchRoute("DELETE", ["admin", "logs"])).toBeNull(); // xoá nhật ký không mở
    expect(matchRoute("POST", ["admin", "streaks", "recompute"])).toBeNull();
  });
  it("tham số phải là UUID, không cho .. hay rỗng", () => {
    expect(matchRoute("GET", ["me", "transactions", "abc"])).toBeNull();
    expect(matchRoute("GET", ["me", "transactions", ".."])).toBeNull();
    expect(matchRoute("GET", ["me", "", "transactions"])).toBeNull();
    const m = matchRoute("PATCH", ["admin", "data", "users", U, "transactions", T.toUpperCase()]);
    expect(m?.params).toEqual({ userId: U, id: T });
    expect(m?.route.accessHeader).toBe(true);
    expect(m && buildPath(m.route, m.params)).toBe(`/admin/data/users/${U}/transactions/${T}`);
  });
  it("route tĩnh ưu tiên hơn route có tham số", () => {
    expect(matchRoute("GET", ["admin", "logs", "stats"])?.route.pattern).toBe("/admin/logs/stats");
    expect(matchRoute("GET", ["admin", "streaks", "audits"])?.route.pattern).toBe("/admin/streaks/audits");
  });
  it("body: trường lạ như ownerId/userId bị từ chối", () => {
    const r = matchRoute("PATCH", ["admin", "data", "users", U, "transactions", T])!.route;
    expect(checkBody(r, { version: "1", reason: "Sửa giúp", amount: "1" }).ok).toBe(true);
    expect(checkBody(r, { version: "1", ownerId: U })).toEqual({ ok: false, field: "ownerId" });
    expect(checkBody(r, [1]).ok).toBe(false);
    const get = matchRoute("GET", ["me"])!.route;
    expect(checkBody(get, { a: 1 }).ok).toBe(false);
    expect(checkBody(get, undefined).ok).toBe(true);
  });
  it("query: chỉ giữ khoá được phép", () => {
    const r = matchRoute("GET", ["me", "transactions"])!.route;
    const q = filterQuery(r, new URLSearchParams({ page: "2", userId: U, q: "cafe" }));
    expect(Object.fromEntries(q)).toEqual({ page: "2", q: "cafe" });
  });
  it("quyền dữ liệu người dùng không thay được bằng quyền người dùng", () => {
    const r = matchRoute("GET", ["admin", "data", "users", U, "transactions"])!.route;
    expect(hasAnyPerm([P.nguoiDung, P.vaiTro], r.perms)).toBe(false);
    expect(hasAnyPerm([P.duLieuXem], r.perms)).toBe(true);
    const w = matchRoute("PATCH", ["admin", "data", "users", U, "transactions", T])!.route;
    expect(hasAnyPerm([P.duLieuXem], w.perms)).toBe(false);
  });
});
