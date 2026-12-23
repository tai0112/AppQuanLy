import { describe, expect, it } from "vitest";
import { checkBody, matchRoute, P } from "@/server/lintin/routes";
import { ADMIN_CODES, buildNav } from "@/lib/perms";

describe("P1 giới hạn & lưu trữ (BFF)", () => {
  it("xem cần Nhật ký hệ thống; sửa ngưỡng / tạm dừng upload cần QUAN_TRI.GIOI_HAN", () => {
    for (const p of [["admin", "ops", "storage"], ["admin", "ops", "rejections"], ["admin", "ops", "limits"], ["admin", "ops", "audits"]])
      expect(matchRoute("GET", p)?.route.perms).toEqual([P.nhatKy]);
    expect(matchRoute("PUT", ["admin", "ops", "limits"])?.route.perms).toEqual([P.gioiHan]);
    expect(matchRoute("POST", ["admin", "ops", "limits", "reset"])?.route.perms).toEqual([P.gioiHan]);
    expect(matchRoute("POST", ["admin", "ops", "uploads", "pause"])?.route.perms).toEqual([P.gioiHan]);
    expect(matchRoute("POST", ["admin", "ops", "uploads", "resume"])?.route.perms).toEqual([P.gioiHan]);
    // Xoá thật tệp không mở qua web
    expect(matchRoute("POST", ["admin", "ops", "files", "real-delete"])).toBeNull();
  });
  it("body chỉ nhận trường khai báo", () => {
    const put = matchRoute("PUT", ["admin", "ops", "limits"])!.route;
    expect(checkBody(put, { key: "Uploads.MaxImageBytes", value: 4194304, reason: "x" }).ok).toBe(true);
    expect(checkBody(put, { key: "Uploads.MaxImageBytes", value: 1, reason: "x", actorUserId: "y" }).ok).toBe(false);
  });
  it("menu: mục Giới hạn & lưu trữ theo quyền Nhật ký", () => {
    expect(ADMIN_CODES).toContain("QUAN_TRI.GIOI_HAN");
    const admin = buildNav(["QUAN_TRI.NHAT_KY"]).find((g) => g.key === "admin")!;
    expect(admin.more!.map((i) => i.href)).toContain("/admin/storage");
    const other = buildNav(["QUAN_TRI.VAI_TRO"]).find((g) => g.key === "admin")!;
    expect(other.more!.map((i) => i.href)).not.toContain("/admin/storage");
  });
});
