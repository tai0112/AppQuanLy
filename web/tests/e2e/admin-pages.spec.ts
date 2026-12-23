import { expect, test } from "@playwright/test";
import { login, state } from "./helpers";

const { admin } = state.users;

test("trang quản trị hệ thống: người dùng, vai trò, ma trận quyền, chức năng, nhật ký, chuỗi", async ({ page }) => {
  await login(page, admin);
  for (const [path, text, shot] of [
    ["/admin", "Bảng điều khiển", "07-admin-tong-quan"],
    ["/admin/users", state.users.a.username, "08-admin-nguoi-dung"],
    ["/admin/roles", "E2E quản lý thu chi đầy đủ", "09-admin-vai-tro"],
    ["/admin/operations", "QUAN_TRI.DU_LIEU_GIAO_DICH_XEM", "10-admin-chuc-nang"],
    ["/admin/logs", "Nhật ký API", "11-admin-nhat-ky"],
    ["/admin/streaks", "Chuỗi đăng bài", "12-admin-chuoi"],
    // P1: ADMIN có Nhật ký → xem được; KHÔNG tự có QUAN_TRI.GIOI_HAN → không có nút sửa
    ["/admin/storage", "Yêu cầu bị từ chối", "12b-admin-gioi-han"],
  ] as const) {
    await page.goto(path);
    if (path === "/admin/users") await page.getByLabel("Tìm người dùng").fill(state.run);
    await expect(page.getByText(text).first()).toBeVisible();
    await page.screenshot({ path: `test-results/screenshots/${shot}.png`, fullPage: true, animations: "disabled" });
  }
  await page.goto("/admin/storage");
  await expect(page.getByTestId("ops-storage")).toBeVisible();
  await expect(page.getByRole("button", { name: "Tạm dừng upload" })).toHaveCount(0);
  await page.goto("/admin/roles");
  await page.getByRole("listitem").filter({ hasText: `E2E_SUA_${state.run}` }).getByRole("link", { name: "Phân quyền" }).click();
  await expect(page.getByText("Dữ liệu người dùng — nhạy cảm").first()).toBeVisible();
  await page.screenshot({ path: "test-results/screenshots/13-admin-ma-tran-quyen.png", fullPage: true, animations: "disabled" });
});
