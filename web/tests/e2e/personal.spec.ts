import { expect, test } from "@playwright/test";
import { Bff, login, state } from "./helpers";

const { a, b } = state.users;

test.describe("web cá nhân", () => {
  test("A thấy tổng đúng với dữ liệu app, thêm / sửa / xoá giao dịch", async ({ page }) => {
    await login(page, a);
    await expect(page).toHaveURL(/\/app$/);
    // Dữ liệu dựng: thu 5.000.000, chi 120.000 + 80.000
    await expect(page.getByTestId("metric-income")).toContainText("5.000.000");
    await expect(page.getByTestId("metric-expense")).toContainText("200.000");
    await expect(page.getByText("Bí mật của B")).toHaveCount(0);
    await page.screenshot({ path: "test-results/screenshots/01-ca-nhan-tong-quan.png", fullPage: true, animations: "disabled" });

    await page.goto("/app/transactions");
    await expect(page.getByText("Ăn trưa A").first()).toBeVisible();
    await page.getByTestId("add-transaction").click();
    const dlg = page.getByRole("dialog");
    await dlg.getByLabel("Số tiền").fill("45.000");
    await dlg.getByLabel("Danh mục").selectOption({ label: "Ăn uống" });
    await dlg.getByLabel("Ghi chú").fill("Bánh mì E2E");
    await dlg.getByRole("button", { name: "Lưu" }).click();
    await expect(dlg).toBeHidden();
    await expect(page.getByText("Bánh mì E2E").first()).toBeVisible();
    await page.screenshot({ path: "test-results/screenshots/02-ca-nhan-giao-dich.png", fullPage: true, animations: "disabled" });

    await page.getByTestId("txn-row").filter({ hasText: "Bánh mì E2E" }).click();
    await page.getByRole("dialog", { name: "Chi tiết giao dịch" }).getByRole("button", { name: "Sửa", exact: true }).click();
    const edit = page.getByRole("dialog", { name: "Sửa giao dịch" });
    await edit.getByLabel("Số tiền").fill("50.000");
    await edit.getByRole("button", { name: "Lưu" }).click();
    await expect(edit).toBeHidden();
    await expect(page.getByText("50.000").first()).toBeVisible();

    await page.getByTestId("txn-row").filter({ hasText: "Bánh mì E2E" }).click();
    await page.getByRole("dialog", { name: "Chi tiết giao dịch" }).getByRole("button", { name: "Xoá", exact: true }).click();
    await page.getByRole("dialog", { name: "Xoá giao dịch?" }).getByRole("button", { name: "Xoá" }).click();
    await expect(page.getByText("Bánh mì E2E")).toHaveCount(0);
  });

  test("B không thấy và không sửa được dữ liệu của A (gọi BFF trực tiếp)", async ({ playwright }) => {
    const req = await playwright.request.newContext({ baseURL: process.env.E2E_BASE_URL ?? "http://localhost:3100" });
    const bb = await Bff.login(req, b);
    const list = await bb.call("GET", "/me/transactions?pageSize=100");
    expect(list.status).toBe(200);
    const notes = (list.data as { items: { note: string }[] }).items.map((x) => x.note);
    expect(notes).toContain("Bí mật của B");
    expect(notes).not.toContain("Ăn trưa A");
    expect((await bb.call("GET", `/me/transactions/${state.finA.txIds[1]}`)).status).toBe(404);
    const patch = await bb.call("PATCH", `/me/transactions/${state.finA.txIds[1]}`, {
      body: { version: "1", type: 1, amount: "1", accountId: state.finA.accountId, categoryId: state.finA.catOut, occurredAt: new Date().toISOString(), note: null },
    });
    expect(patch.status).toBe(404);
    // Không giả danh: trường lạ trong body bị chặn ở BFF
    const spoof = await bb.call("POST", "/me/transactions", { body: { userId: a.id, type: 1, amount: "1" } });
    expect(spoof.status).toBe(400);
    await req.dispose();
  });

  test("BFF: chưa đăng nhập, thiếu CSRF, sai Origin, route không có trong danh sách", async ({ playwright }) => {
    const req = await playwright.request.newContext({ baseURL: process.env.E2E_BASE_URL ?? "http://localhost:3100" });
    expect((await req.get("/bff/api/me")).status()).toBe(401);
    const aa = await Bff.login(req, a);
    expect((await aa.call("GET", "/me")).status).toBe(200);
    const body = { type: 1, amount: "1000", accountId: state.finA.accountId, categoryId: state.finA.catOut, occurredAt: new Date().toISOString(), note: "csrf" };
    expect((await aa.call("POST", "/me/transactions", { body, csrf: null })).status).toBe(403);
    expect((await aa.call("POST", "/me/transactions", { body, origin: "https://evil.example" })).status).toBe(403);
    expect((await aa.call("GET", "/sync/pull")).status).toBe(404);
    expect((await aa.call("GET", "/admin/users/paged")).status).toBe(403);
    expect((await aa.call("GET", `/admin/data/users/${b.id}/transactions`)).status).toBe(403);
    await req.dispose();
  });

  test("mất phiên (cookie bị xoá / refresh thất bại) → về đăng nhập, không lộ dữ liệu", async ({ page, context }) => {
    await login(page, a);
    await context.clearCookies();
    // Trang đang mở tự phát hiện 401 và chuyển về đăng nhập; điều hướng mới có thể bị huỷ giữa chừng → bỏ qua lỗi đó
    await page.goto("/app/transactions").catch(() => undefined);
    await expect(page).toHaveURL(/\/login/);
    await expect(page.getByText("Ăn trưa A")).toHaveCount(0);
  });

  test("đăng xuất ở một tab → tab khác bị đưa về đăng nhập", async ({ page, context }) => {
    await login(page, a);
    const other = await context.newPage();
    await other.goto("/app/transactions");
    await expect(other.getByText("Ăn trưa A").first()).toBeVisible();
    await page.getByRole("button", { name: "Đăng xuất" }).first().click();
    await page.waitForURL(/\/login/);
    await other.reload();
    await expect(other).toHaveURL(/\/login/);
  });
});

test("@mobile giao diện cá nhân trên điện thoại", async ({ page }) => {
  await login(page, a);
  await expect(page.getByTestId("metric-income")).toBeVisible();
  await page.goto("/app/transactions");
  await expect(page.getByText("Ăn trưa A").filter({ visible: true }).first()).toBeVisible();
  await page.screenshot({ path: "test-results/screenshots/03-mobile-giao-dich.png", fullPage: true, animations: "disabled" });
});

test("sai mật khẩu → báo lỗi ngay trên form, không bị coi là hết phiên", async ({ page }) => {
  await page.goto("/login");
  await page.getByLabel("Email hoặc tên đăng nhập").fill(a.username);
  await page.getByLabel("Mật khẩu", { exact: true }).fill("sai-mat-khau");
  await page.getByRole("button", { name: "Đăng nhập" }).click();
  await expect(page.getByRole("alert").filter({ hasText: /\S/ })).not.toContainText("hết hạn");
  await expect(page.getByRole("alert").filter({ hasText: /\S/ })).toBeVisible();
  await expect(page).not.toHaveURL(/expired=1/);
  await login(page, a);
  await expect(page).toHaveURL(/\/app/);
});
