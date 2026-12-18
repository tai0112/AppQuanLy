import { expect, test } from "@playwright/test";
import { adminWrite, base, Bff, login, reason, state } from "./helpers";

// Chỉ chạy khi API bật WebData__AdminWriteEnabled=true (môi trường thử). Đặt E2E_ADMIN_WRITE=1.
test.skip(!adminWrite, "cần AdminWriteEnabled=true trên API thử");

const { a, b, editor } = state.users;

test("admin sửa giao dịch của A có lý do + xác nhận; chỉ A thay đổi; nhật ký trước/sau", async ({ page, playwright }) => {
  await login(page, editor);
  await page.goto(`/admin/users/${a.id}/data`);
  await page.getByLabel("Mục đích truy cập").fill(reason);
  await page.getByText("Xem và sửa giao dịch đơn giản").click();
  await page.getByRole("button", { name: "Mở phiên" }).click();
  const banner = page.getByRole("region", { name: "Đối tượng đang quản lý" });
  await expect(banner).toContainText("Xem & sửa");
  await page.getByRole("tab", { name: "Giao dịch" }).click();
  await page.getByRole("row", { name: /Cà phê A/ }).getByRole("button", { name: "Sửa giao dịch" }).click();
  const dlg = page.getByRole("dialog");
  await expect(dlg).toContainText(a.displayName); // form luôn ghi rõ chủ dữ liệu
  await dlg.getByLabel("Số tiền").fill("60.000");
  await dlg.getByLabel(/Lý do/).fill("Người dùng báo nhập nhầm số tiền");
  await dlg.getByRole("button", { name: "Xem lại thay đổi" }).click();
  const review = page.getByRole("dialog", { name: "Xác nhận sửa dữ liệu người dùng" });
  await expect(review).toContainText("80.000");
  await expect(review).toContainText("60.000");
  await expect(review).toContainText(a.displayName);
  await page.screenshot({ path: "test-results/screenshots/06-admin-sua-xac-nhan.png", fullPage: true, animations: "disabled" });
  await review.getByRole("button", { name: "Xác nhận lưu" }).click();
  await expect(page.getByRole("dialog")).toBeHidden();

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
