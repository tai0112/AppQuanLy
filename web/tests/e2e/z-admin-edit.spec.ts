import { expect, test } from "@playwright/test";
import { adminWrite, base, Bff, login, openAccess, reason, state } from "./helpers";

// Chỉ chạy khi API bật WebData__AdminWriteEnabled=true (môi trường thử). Đặt E2E_ADMIN_WRITE=1.
test.skip(!adminWrite, "cần AdminWriteEnabled=true trên API thử");

const { a, b, editor, creator } = state.users;

test("admin sửa giao dịch của A có lý do + xác nhận; chỉ A thay đổi; nhật ký trước/sau", async ({ page, playwright }) => {
  await login(page, editor);
  await openAccess(page, a.id, true);
  const banner = page.getByRole("region", { name: "Đối tượng đang quản lý" });
  await expect(banner).toContainText("Xem & ghi");
  await page.getByTestId("txn-row").filter({ hasText: "Cà phê A" }).first().click();
  await page.getByRole("dialog", { name: "Chi tiết giao dịch" }).getByRole("button", { name: "Sửa", exact: true }).click();
  const dlg = page.getByRole("dialog", { name: /^Sửa giao dịch của/ });
  await expect(dlg).toContainText(a.displayName); // form luôn ghi rõ chủ dữ liệu
  await dlg.getByLabel("Số tiền").fill("60.000");
  await dlg.getByLabel(/Lý do/).fill("Người dùng báo nhập nhầm số tiền");
  await dlg.getByRole("button", { name: "Xem lại" }).click();
  const review = page.getByRole("dialog", { name: "Xác nhận sửa dữ liệu người dùng" });
  await expect(review).toContainText("80.000");
  await expect(review).toContainText("60.000");
  await expect(review).toContainText(a.displayName);
  await page.screenshot({ path: "test-results/screenshots/06-admin-sua-xac-nhan.png", fullPage: true, animations: "disabled" });
  await review.getByRole("button", { name: "Xác nhận lưu" }).click();
  await expect(page.getByRole("dialog")).toHaveCount(0);

  // A thấy chi giảm 20.000; B không đổi
  const req = await playwright.request.newContext({ baseURL: base });
  const aa = await Bff.login(req, a);
  const tx = (await aa.call("GET", `/me/transactions/${state.finA.txIds[2]}`)).data as { amount: string; revision: number };
  expect(tx.amount).toBe("60000");
  expect(tx.revision).toBeGreaterThan(0);
  const bb = await Bff.login(await playwright.request.newContext({ baseURL: base }), b);
  expect(((await bb.call("GET", `/me/transactions/${state.finB.txIds[0]}`)).data as { amount: string }).amount).toBe("777000");

  // Nhật ký trước/sau
  const e = await Bff.login(await playwright.request.newContext({ baseURL: base }), editor);
  const audits = (await e.call("GET", `/admin/data/audits?ownerId=${a.id}`)).data as { items: { action: string; result: string; beforeJson?: string; afterJson?: string }[] };
  const upd = audits.items.find((x) => x.action === "update_transaction" && x.result === "ok");
  expect(upd?.beforeJson).toContain("80000");
  expect(upd?.afterJson).toContain("60000");
});

test("xung đột: A sửa trên app/web sau khi admin mở form → admin nhận 409, không ghi đè", async ({ playwright }) => {
  const e = await Bff.login(await playwright.request.newContext({ baseURL: base }), editor);
  const open = await e.call("POST", `/admin/data/users/${a.id}/access`, { body: { reason, mode: "edit", module: "finance" } });
  const acc = (open.data as { accessId: string }).accessId;
  const id = state.finA.txIds[1]!;
  const stale = (await e.call("GET", `/admin/data/users/${a.id}/transactions/${id}`, { accessId: acc })).data as { version: string; occurredAt: string };
  const aa = await Bff.login(await playwright.request.newContext({ baseURL: base }), a);
  const mine = (await aa.call("GET", `/me/transactions/${id}`)).data as { version: string; occurredAt: string };
  const body = { type: 1, accountId: state.finA.accountId, categoryId: state.finA.catOut, occurredAt: mine.occurredAt, note: "Ăn trưa A" };
  expect((await aa.call("PATCH", `/me/transactions/${id}`, { body: { ...body, version: mine.version, amount: "125000" } })).status).toBe(200);
  const r = await e.call("PATCH", `/admin/data/users/${a.id}/transactions/${id}`, { accessId: acc, body: { ...body, version: stale.version, amount: "1", reason } });
  expect(r.status).toBe(409);
  expect(((await aa.call("GET", `/me/transactions/${id}`)).data as { amount: string }).amount).toBe("125000");
});

test("đồng bộ app: thiết bị cũ gửi bản trước khi admin sửa → bị từ chối revision_conflict, dữ liệu web giữ nguyên", async () => {
  // Gọi thẳng API .NET bằng token của A như app (không qua BFF)
  const login = await fetch(`${state.api}/auth/login`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ login: a.username, password: a.password }) });
  const token = (await login.json()).data.accessToken as string;
  const id = state.finA.txIds[2]!;
  const ts = new Date().toISOString();
  const push = await fetch(`${state.api}/sync/push`, {
    method: "POST",
    headers: { "content-type": "application/json", authorization: `Bearer ${token}` },
    body: JSON.stringify({
      changes: [{ entity: "transactions", data: { id, type: 1, amount: 80000, currencyCode: "VND", accountId: state.finA.accountId, categoryId: state.finA.catOut, occurredAt: ts, note: "Cà phê A (offline)", createdAt: ts, updatedAt: ts } }],
    }),
  });
  const res = (await push.json()).data as { rejected: { reason: string }[] };
  expect(res.rejected[0]?.reason).toBe("revision_conflict");
});

type Sum = { income: string; expense: string };
// Cùng một khoảng cố định quanh hôm nay (tránh lệch khi qua nửa đêm)
const win = `from=${new Date(Date.now() - 30 * 86_400_000).toISOString()}&toExclusive=${new Date(Date.now() + 86_400_000).toISOString()}&tz=Asia/Ho_Chi_Minh`;
const periodSum = async (c: Awaited<ReturnType<typeof Bff.login>>) => {
  const r = await c.call("GET", `/me/finance/summary?${win}`);
  expect(r.status).toBe(200);
  const d = r.data as Sum;
  return { income: d.income, expense: d.expense };
};

test("plan: admin thêm 120.000 chi cho A → sửa 100.000 → xoá mềm; tổng của A đổi đúng từng bước, B không đổi, nhật ký đủ", async ({ page, playwright }) => {
  const aa = await Bff.login(await playwright.request.newContext({ baseURL: base }), a);
  const bb = await Bff.login(await playwright.request.newContext({ baseURL: base }), b);
  const a0 = await periodSum(aa);
  const b0 = await periodSum(bb);
  const note = `Admin nhập hộ ${Date.now()}`;

  await login(page, editor);
  await openAccess(page, a.id, true);
  await expect(page.getByRole("region", { name: "Đối tượng đang quản lý" })).toContainText("thêm");
  await page.getByTestId("add-transaction").click();
  const dlg = page.getByRole("dialog");
  await expect(dlg).toContainText(a.displayName);
  await dlg.getByLabel(/Số tiền/).fill("120.000");
  await dlg.getByLabel("Danh mục").selectOption(state.finA.catOut);
  await dlg.getByLabel("Ghi chú").fill(note);
  await dlg.getByLabel(/Lý do thêm/).fill("Người dùng nhờ nhập hộ hoá đơn");
  await dlg.getByRole("button", { name: "Xem lại" }).click();
  const review = page.getByRole("dialog", { name: "Xác nhận thêm giao dịch cho người dùng" });
  await expect(review).toContainText("120.000");
  await page.screenshot({ path: "test-results/screenshots/40-admin-them-xac-nhan.png", fullPage: true, animations: "disabled" });
  await review.getByRole("button", { name: "Xác nhận lưu" }).click();
  await expect(page.getByRole("dialog")).toHaveCount(0);
  await expect(page.getByTestId("txn-row").filter({ hasText: note })).toContainText("120.000");
  expect(Number((await periodSum(aa)).expense) - Number(a0.expense)).toBe(120000);

  // sửa 120.000 → 100.000
  await page.getByTestId("txn-row").filter({ hasText: note }).first().click();
  await page.getByRole("dialog", { name: "Chi tiết giao dịch" }).getByRole("button", { name: "Sửa", exact: true }).click();
  const edit = page.getByRole("dialog", { name: /^Sửa giao dịch của/ });
  await edit.getByLabel(/Số tiền/).fill("100.000");
  await edit.getByLabel(/Lý do sửa/).fill("Người dùng báo sai số tiền");
  await edit.getByRole("button", { name: "Xem lại" }).click();
  await page.getByRole("dialog", { name: "Xác nhận sửa dữ liệu người dùng" }).getByRole("button", { name: "Xác nhận lưu" }).click();
  await expect(page.getByRole("dialog")).toHaveCount(0);
  await expect(page.getByTestId("txn-row").filter({ hasText: note })).toContainText("100.000");
  expect(Number((await periodSum(aa)).expense) - Number(a0.expense)).toBe(100000);

  // xoá mềm: hộp xác nhận ghi rõ người, số tiền; bắt buộc lý do
  await page.getByTestId("txn-row").filter({ hasText: note }).first().click();
  await page.getByRole("dialog", { name: "Chi tiết giao dịch" }).getByRole("button", { name: "Xoá", exact: true }).click();
  const del = page.getByRole("dialog", { name: "Xoá giao dịch của người dùng?" });
  await expect(del).toContainText(a.displayName);
  await expect(del).toContainText("100.000");
  await del.getByRole("button", { name: "Xoá" }).click();
  await expect(del).toContainText("tối thiểu 5 ký tự");
  await del.getByRole("textbox").fill("Người dùng yêu cầu xoá khoản trùng");
  await page.screenshot({ path: "test-results/screenshots/41-admin-xoa-xac-nhan.png", fullPage: true, animations: "disabled" });
  await del.getByRole("button", { name: "Xoá" }).click();
  await expect(page.getByTestId("txn-row").filter({ hasText: note })).toHaveCount(0);
  const a3 = await periodSum(aa);
  expect(a3.expense).toBe(a0.expense);
  expect(a3.income).toBe(a0.income);
  expect(await periodSum(bb)).toEqual(b0);

  const e = await Bff.login(await playwright.request.newContext({ baseURL: base }), editor);
  const audits = (await e.call("GET", `/admin/data/audits?ownerId=${a.id}`)).data as { items: { action: string; result: string }[] };
  for (const act of ["create_transaction", "update_transaction", "delete_transaction"]) expect(audits.items.some((x) => x.action === act && x.result === "ok"), act).toBe(true);
});

test("quyền ghi tách riêng: người chỉ có TAO thêm được nhưng không thấy nút sửa / xoá, gọi thẳng PATCH / DELETE bị 403", async ({ page, playwright }) => {
  await login(page, creator);
  await openAccess(page, a.id, true);
  await expect(page.getByRole("region", { name: "Đối tượng đang quản lý" })).toContainText("thêm");
  await expect(page.getByTestId("add-transaction")).toBeVisible();
  await page.getByTestId("txn-row").first().click();
  await expect(page.getByRole("dialog", { name: "Chi tiết giao dịch" }).getByRole("button", { name: /^(Sửa|Xoá)$/ })).toHaveCount(0);
  await page.keyboard.press("Escape");

  const c = await Bff.login(await playwright.request.newContext({ baseURL: base }), creator);
  const acc = ((await c.call("POST", `/admin/data/users/${a.id}/access`, { body: { reason, mode: "edit", module: "finance" } })).data as { accessId: string }).accessId;
  const id = state.finA.txIds[0]!;
  const t = (await c.call("GET", `/admin/data/users/${a.id}/transactions/${id}`, { accessId: acc })).data as { version: string; occurredAt: string; amount: string };
  const body = { type: 2, accountId: state.finA.accountId, categoryId: state.finA.catIn, occurredAt: t.occurredAt, note: "x", amount: "1", version: t.version, reason };
  expect((await c.call("PATCH", `/admin/data/users/${a.id}/transactions/${id}`, { accessId: acc, body })).status).toBe(403);
  expect((await c.call("DELETE", `/admin/data/users/${a.id}/transactions/${id}`, { accessId: acc, body: { version: t.version, reason } })).status).toBe(403);
  const newId = crypto.randomUUID();
  const created = await c.call("POST", `/admin/data/users/${a.id}/transactions`, {
    accessId: acc,
    body: { id: newId, type: 1, amount: "1000", accountId: state.finA.accountId, categoryId: state.finA.catOut, occurredAt: new Date(Date.now() - 86_400_000 * 400).toISOString(), note: "TAO thử", reason },
  });
  expect(created.status).toBe(200);
  expect(((await c.call("GET", `/admin/data/users/${a.id}/transactions/${newId}`, { accessId: acc })).data as { amount: string }).amount).toBe("1000");
});
