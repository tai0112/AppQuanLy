import { expect, test } from "@playwright/test";
import { adminWrite, base, Bff, login, reason, state } from "./helpers";

const { a, b, admin, viewer, editor, usermgr } = state.users;
const ctx = (pw: import("@playwright/test").PlaywrightWorkerArgs["playwright"]) => pw.request.newContext({ baseURL: base });

test.describe("quản trị dữ liệu người dùng", () => {
  test("admin chỉ xem: mở phiên có mục đích, banner chủ dữ liệu + người thao tác, không có nút sửa, có nhật ký", async ({ page }) => {
    await login(page, viewer);
    await page.goto(`/admin/users/${a.id}/data`);
    const banner = page.getByRole("region", { name: "Đối tượng đang quản lý" });
    await expect(banner).toContainText(a.displayName);
    await expect(banner).toContainText(`@${a.username}`);
    await expect(banner).toContainText(viewer.displayName);
    await expect(banner).not.toContainText(`${a.username}@example.test`); // email bị che
    await page.getByLabel("Mục đích truy cập").fill(reason);
    await page.getByRole("button", { name: "Mở phiên" }).click();
    await expect(banner).toContainText("Chỉ xem");
    // Mở phiên → vào thẳng "Lịch sử thu chi", tất cả thời gian
    await expect(page.getByRole("tab", { name: "Lịch sử thu chi" })).toHaveAttribute("aria-selected", "true");
    await expect(page.getByText("Ăn trưa A").first()).toBeVisible();
    await expect(page.getByText("Bí mật của B")).toHaveCount(0);
    await expect(page.getByTestId("add-transaction")).toHaveCount(0);
    // Ngăn chi tiết: chỉ xem → không có nút Sửa / Xoá
    await page.getByTestId("txn-row").filter({ hasText: "Ăn trưa A" }).first().click();
    const detail = page.getByRole("dialog", { name: "Chi tiết giao dịch" });
    await expect(detail).toBeVisible();
    await expect(detail.getByRole("button", { name: "Sửa", exact: true })).toHaveCount(0);
    await expect(detail.getByRole("button", { name: "Xoá", exact: true })).toHaveCount(0);
    await page.keyboard.press("Escape");
    await page.screenshot({ path: "test-results/screenshots/04-admin-xem-du-lieu.png", fullPage: true, animations: "disabled" });
  });

  // Commit 578a499: lịch sử truy cập chỉ dành cho tài khoản quản trị → người dùng thường (A) bị đưa về trang đầu của mình
  test("A (người dùng thường) không vào được lịch sử truy cập — chỉ quản trị", async ({ page }) => {
    await login(page, a);
    await page.goto("/app/history");
    await expect(page).not.toHaveURL(/\/app\/history/);
    await expect(page.getByTestId("access-history")).toHaveCount(0);
  });

  test("API trực tiếp: thiếu phiên truy cập, phiên của người khác, sai chủ bản ghi, chỉ xem không sửa được", async ({ playwright }) => {
    const req = await ctx(playwright);
    const v = await Bff.login(req, viewer);
    // Không có X-Data-Access-Id → 403
    expect((await v.call("GET", `/admin/data/users/${a.id}/transactions`)).status).toBe(403);
    const open = await v.call("POST", `/admin/data/users/${b.id}/access`, { body: { reason, mode: "view", module: "finance" } });
    expect(open.status).toBe(200);
    const accessB = (open.data as { accessId: string }).accessId;
    // Phiên mở cho B không dùng được cho A
    expect((await v.call("GET", `/admin/data/users/${a.id}/transactions`, { accessId: accessB })).status).toBe(403);
    // Giao dịch của A không đọc được qua URL của B
    expect((await v.call("GET", `/admin/data/users/${b.id}/transactions/${state.finA.txIds[1]}`, { accessId: accessB })).status).toBe(404);
    // Chỉ xem → PATCH bị chặn (BFF chặn vì thiếu quyền SUA; API cũng chặn)
    const tx = (await v.call("GET", `/admin/data/users/${b.id}/transactions/${state.finB.txIds[0]}`, { accessId: accessB })).data as { version: string };
    const p = await v.call("PATCH", `/admin/data/users/${b.id}/transactions/${state.finB.txIds[0]}`, {
      accessId: accessB,
      body: { version: tx.version, type: 1, amount: "1", accountId: state.finB.accountId, categoryId: state.finB.catOut, occurredAt: new Date().toISOString(), note: null, reason },
    });
    expect(p.status).toBe(403);
    // Phiên truy cập của viewer không dùng được bởi editor
    const e = await Bff.login(await ctx(playwright), editor);
    expect((await e.call("GET", `/admin/data/users/${b.id}/transactions`, { accessId: accessB })).status).toBe(403);
    await req.dispose();
  });

  test("chỉ quản lý tài khoản: thấy danh sách người dùng nhưng không xem được dữ liệu tài chính", async ({ page, playwright }) => {
    await login(page, usermgr);
    await page.goto("/admin/users");
    await expect(page.getByRole("heading", { name: /Người dùng/ }).first()).toBeVisible();
    await page.getByLabel("Tìm người dùng").fill(a.username);
    await expect(page.getByText(a.username).first()).toBeVisible();
    await page.screenshot({ path: "test-results/screenshots/05-quan-ly-tai-khoan.png", fullPage: true, animations: "disabled" });
    await page.goto(`/admin/users/${a.id}/data`);
    await expect(page.getByText(/Cần quyền QUAN_TRI.DU_LIEU_GIAO_DICH_XEM/)).toBeVisible();
    const m = await Bff.login(await ctx(playwright), usermgr);
    expect((await m.call("POST", `/admin/data/users/${a.id}/access`, { body: { reason, mode: "view", module: "finance" } })).status).toBe(403);
  });

  test("ADMIN mặc định không có quyền dữ liệu người dùng", async ({ playwright }) => {
    const ad = await Bff.login(await ctx(playwright), admin);
    expect((await ad.call("GET", `/admin/data/users/${a.id}`)).status).toBe(403);
    const caps = await ad.call("GET", "/admin/data/capabilities");
    expect(caps.status).toBe(200);
    expect((caps.data as { canView: boolean }).canView).toBe(false);
  });

  test("thu hồi quyền khi đang mở phiên → yêu cầu tiếp theo bị chặn", async ({ playwright }) => {
    const ad = await Bff.login(await ctx(playwright), admin);
    // Tạo người xem tạm từ vai trò xem của viewer: dùng chính viewer rồi trả lại vai trò sau
    const users = (await ad.call("GET", `/admin/users/paged?q=${viewer.username}`)).data as { items: { id: string; roleIds: string[] }[] };
    const before = users.items[0]!.roleIds;
    const v = await Bff.login(await ctx(playwright), viewer);
    const open = await v.call("POST", `/admin/data/users/${a.id}/access`, { body: { reason, mode: "view", module: "finance" } });
    const acc = (open.data as { accessId: string }).accessId;
    expect((await v.call("GET", `/admin/data/users/${a.id}/transactions`, { accessId: acc })).status).toBe(200);
    const roles = (await ad.call("GET", "/admin/roles")).data as { id: string; code: string }[];
    const keep = before.filter((id) => !roles.find((r) => r.id === id)?.code.startsWith("E2E_XEM"));
    expect((await ad.call("PUT", `/admin/users/${viewer.id}/roles`, { body: { ids: keep } })).status).toBe(200);
    try {
      expect((await v.call("GET", `/admin/data/users/${a.id}/transactions`, { accessId: acc })).status).toBe(403);
    } finally {
      expect((await ad.call("PUT", `/admin/users/${viewer.id}/roles`, { body: { ids: before } })).status).toBe(200);
    }
  });

  test("cờ sửa của admin: khi tắt, phiên chế độ sửa bị từ chối", async ({ playwright }) => {
    test.skip(adminWrite, "chạy khi AdminWriteEnabled=false");
    const e = await Bff.login(await ctx(playwright), editor);
    const r = await e.call("POST", `/admin/data/users/${a.id}/access`, { body: { reason, mode: "edit", module: "finance" } });
    expect(r.status).toBe(403);
    expect(r.json?.error?.code).toBe("FEATURE_DISABLED");
  });
});
