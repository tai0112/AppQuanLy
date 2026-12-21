import { expect, it } from "vitest";
import { buildNav, personalHome } from "../src/lib/perms";
import { hasAnyPerm, matchRoute } from "../src/server/lintin/routes";

const finance = ["TAI_CHINH.GIAO_DICH"];
const admin = [...finance, "QUAN_TRI.NGUOI_DUNG"];
const links = (codes: string[]) => buildNav(codes).flatMap(g => [...g.items, ...(g.more ?? [])].map(i => i.href));

it("keeps transactions but hides access history for personal accounts", () => {
  expect(links(finance)).toContain("/app/transactions");
  expect(links(finance)).not.toContain("/app/history");
  expect(personalHome(["TAI_CHINH.THONG_KE"])).toBe("/no-access");
});

it("separates personal history from system-wide audit permission", () => {
  const personal = matchRoute("GET", ["me", "data-audits"])!.route;
  const system = matchRoute("GET", ["admin", "data", "audits"])!.route;
  expect(hasAnyPerm(finance, personal.perms)).toBe(false);
  expect(hasAnyPerm(admin, personal.perms)).toBe(true);
  expect(links(admin)).toContain("/app/history");
  expect(hasAnyPerm(admin, system.perms)).toBe(false);
  expect(links(["QUAN_TRI.DU_LIEU_NHAT_KY"])).toContain("/admin/data-audits");
});
