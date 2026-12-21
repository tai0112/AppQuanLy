import { expect, test, type Page } from "@playwright/test";
import { Bff, login, openAccess, shot, state } from "./helpers";

// Web V4 đợt C · Kế hoạch: Ngân sách (định mức thật) + Hũ tiết kiệm (nạp / rút qua quy tắc máy chủ), quản trị chỉ đọc, ẩn menu khi thiếu quyền.
const { d, p, planadmin, viewer, np } = state.users;
const D = state.finD;
const P = D.periodKey;
const catId = (name: string) => D.categories.find((x) => x.name === name)!.id;

async function noHorizontalOverflow(page: Page) {
  const [sw, cw] = await page.evaluate(() => [document.documentElement.scrollWidth, document.documentElement.clientWidth]);
  expect(sw, "không tràn ngang").toBeLessThanOrEqual(cw + 1);
}

test("Ngân sách (D): Ăn uống vượt 100% → đỏ; bấm dòng → đúng 3 khoản chi 2.650.000; Quay lại giữ kỳ; chưa có hạn mức; chi lớn nhất; ẩn số", async ({ page }) => {
  await login(page, d);
  await page.goto(`/app/budgets?m=${P}`);
  const food = page.getByTestId(`budget-${D.budgets.food}`);
  await expect(food).toContainText("132,5%");
  await expect(food).toContainText("2.650.000 ₫ / 2.000.000 ₫");
  await expect(food).toContainText("Vượt 650.000 ₫");
  await expect(food.locator("b.text-expense")).toBeVisible();
  await expect(page.getByTestId(`budget-${D.budgets.shop}`)).toContainText("1.630.000 ₫ / 3.000.000 ₫");
  await expect(page.getByTestId(`unbudgeted-${catId("Nhà ở")}`)).toContainText("4.200.000");
  // Tổng 2 hạn mức danh mục: 5.000.000 − (2.650.000 + 1.630.000) = 720.000 còn lại
  await expect(page.getByTestId("budget-headline")).toContainText("720.000");
  await expect(page.getByTestId("top-expense").first()).toContainText("Tiền thuê nhà");
  await expect(page.getByTestId("top-expense")).toHaveCount(5);
  await noHorizontalOverflow(page);

  await food.click();
  await expect(page).toHaveURL(new RegExp(`/app/transactions\\?.*type=1.*category=${catId("Ăn uống")}`));
  await expect(page.getByTestId("list-count")).toHaveText("3 giao dịch");
  await expect(page.getByTestId("list-expense")).toContainText("2.650.000");
  await expect(page.getByTestId("active-filters")).toContainText("Danh mục: Ăn uống");
  await page.getByTestId("list-back").click();
  await expect(page).toHaveURL(new RegExp(`/app/budgets\\?m=${P}$`));

  // Mắt ẩn số: che tiền + %
  await page.getByTestId("toggle-hide-amounts").first().click();
  await expect(food).not.toContainText("%");
  await expect(food).not.toContainText(/\d{3}\.\d{3}/);
  await expect(page.getByTestId("budget-headline")).not.toContainText(/\d/);
  await page.getByTestId("toggle-hide-amounts").first().click();

  // Phân tích đủ 6 biểu đồ: thẻ Mức sử dụng ngân sách từ cùng dữ liệu
  await page.goto(`/app/analysis?m=${P}`);
  await expect(page.getByTestId("analysis-budgets").getByTestId(`budget-${D.budgets.food}`)).toContainText("132,5%");
  await expect(page.locator("section.panel h2")).toHaveCount(6);
});

test("Hũ (P): nạp mất phản hồi rồi bấm lại KHÔNG tạo trùng; rút vượt số dư bị chặn; lịch sử có số dư chạy", async ({ page }) => {
  await login(page, p);
  await page.goto("/app/jars");
  const jar = state.finP.jarId;
  await expect(page.getByTestId(`jar-balance-${jar}`)).toHaveText("1.000.000 ₫");
  await expect(page.getByTestId(`jar-pct-${jar}`)).toHaveText("10%");
  // Không có ô nhập đè số dư hũ
  await page.getByTestId(`jar-edit-${jar}`).click();
  await expect(page.getByTestId("jar-form")).toBeVisible();
  await expect(page.getByTestId("jar-form")).not.toContainText("Đã tích lũy (");
  await page.getByTestId("jar-form").getByRole("button", { name: "Hủy" }).click();
  await expect(page.getByTestId("jar-form")).toBeHidden();

  // Lần gửi đầu: máy chủ ghi nhưng trình duyệt mất phản hồi → bấm lại cùng form (cùng mã thao tác) → không ghi thêm
  let calls = 0;
  await page.route("**/bff/api/me/jars/*/moves", async (route) => {
    calls++;
    if (calls === 1) {
      await route.fetch();
      await route.abort("connectionreset");
    } else await route.continue();
  });
  await page.getByTestId(`jar-deposit-${jar}`).click();
  await page.getByTestId("jar-amount").fill("500.000");
  await page.getByTestId("jar-move-save").click();
  await expect(page.getByTestId("jar-move-error")).toContainText("chưa rõ đã lưu");
  await page.getByTestId("jar-move-save").click();
  await expect(page.getByTestId("jar-move-form")).toBeHidden();
  expect(calls).toBe(2);
  await page.unroute("**/bff/api/me/jars/*/moves");
  await expect(page.getByTestId(`jar-balance-${jar}`)).toHaveText("1.500.000 ₫");
  await expect(page.getByTestId(`jar-pct-${jar}`)).toHaveText("15%");

  await page.getByTestId(`jar-ledger-${jar}`).click();
  await expect(page.getByTestId("jar-move")).toHaveCount(2);
  await expect(page.getByTestId("jar-move").first()).toContainText("+500.000 ₫");
  await expect(page.getByTestId("jar-move").first()).toContainText("Số dư 1.500.000 ₫");
  await page.keyboard.press("Escape");
  await expect(page.getByTestId("jar-move")).toHaveCount(0);

  // Rút vượt số dư → máy chủ từ chối, số dư giữ nguyên
  await page.getByTestId(`jar-withdraw-${jar}`).click();
  await page.getByTestId("jar-amount").fill("1.500.001");
  await page.getByTestId("jar-move-save").click();
  await expect(page.getByTestId("jar-move-error")).toContainText("Vượt số dư");
  await page.keyboard.press("Escape");
  await expect(page.getByTestId("jar-move-form")).toBeHidden();
  await expect(page.getByTestId(`jar-balance-${jar}`)).toHaveText("1.500.000 ₫");

  // Gửi thẳng BFF: cùng mã + cùng nội dung → trả bản cũ; trường số dư lạ → 400
  const bff = await Bff.login(page.request, p);
  const id = crypto.randomUUID();
  const body = { id, kind: "deposit", amount: "1000", accountId: state.finP.accountId, note: null };
  const r1 = await bff.call("POST", `/me/jars/${jar}/moves`, { body });
  const r2 = await bff.call("POST", `/me/jars/${jar}/moves`, { body });
  expect(r1.status).toBe(200);
  expect(r2.status).toBe(200);
  expect((r2.data as { jar: { balance: string } }).jar.balance).toBe("1501000");
  expect((await bff.call("POST", `/me/jars/${jar}/moves`, { body: { ...body, amount: "2000" } })).status).toBe(409);
  expect((await bff.call("PATCH", `/me/jars/${jar}`, { body: { version: "1", name: "x", targetAmount: "1", balance: "999999" } })).status).toBe(400);
  await shot(page, "v4-plan-jars");
});

test("quản trị: xem Ngân sách / Hũ của người dùng CHỈ ĐỌC với quyền riêng + phiên; chỉ có quyền xem giao dịch → không có tab", async ({ page, browser }) => {
  await login(page, planadmin);
  await openAccess(page, d.id);
  await page.getByRole("tab", { name: "Ngân sách" }).click();
  await expect(page.getByTestId(`budget-${D.budgets.food}`)).toBeVisible();
  await expect(page.getByTestId("budget-manage")).toHaveCount(0);
  // Bấm định mức → danh sách khoản chi của người dùng (tab Lịch sử thu chi), Quay lại về tab Ngân sách
  await page.getByTestId(`budget-${D.budgets.food}`).click();
  await expect(page.getByRole("tab", { name: "Lịch sử thu chi" })).toHaveAttribute("aria-selected", "true");
  await expect(page.getByTestId("list-count")).toHaveText("3 giao dịch");
  await page.getByTestId("list-back").click();
  await expect(page.getByRole("tab", { name: "Ngân sách" })).toHaveAttribute("aria-selected", "true");

  await openAccess(page, p.id);
  await page.getByRole("tab", { name: "Hũ tiết kiệm" }).click();
  const jar = state.finP.jarId;
  await expect(page.getByTestId(`jar-${jar}`)).toBeVisible();
  await expect(page.getByTestId(`jar-deposit-${jar}`)).toHaveCount(0);
  await expect(page.getByTestId(`jar-withdraw-${jar}`)).toHaveCount(0);
  await expect(page.getByTestId(`jar-edit-${jar}`)).toHaveCount(0);
  await expect(page.getByTestId("jar-create")).toHaveCount(0);
  await page.getByTestId(`jar-ledger-${jar}`).click();
  await expect(page.getByTestId("jar-move").first()).toBeVisible();

  // BFF: không có đường ghi cho quản trị
  const admin = await Bff.login(page.request, planadmin);
  expect((await admin.call("POST", `/admin/data/users/${p.id}/jars/${jar}/moves`, { body: {} })).status).toBe(404);

  const ctx = await browser.newContext();
  const other = await ctx.newPage();
  await login(other, viewer);
  await openAccess(other, d.id);
  await expect(other.getByRole("tab", { name: "Phân tích" })).toBeVisible();
  await expect(other.getByRole("tab", { name: "Ngân sách" })).toHaveCount(0);
  await expect(other.getByRole("tab", { name: "Hũ tiết kiệm" })).toHaveCount(0);
  await ctx.close();
});

test("thiếu quyền Định mức / Hũ (NP): menu không có nhóm Kế hoạch, vào thẳng trang bị chặn, BFF 403", async ({ page }) => {
  await login(page, np);
  await page.goto("/app");
  const nav = page.getByRole("navigation").first();
  await expect(nav).toContainText("Giao dịch");
  await expect(page.getByRole("link", { name: "Ngân sách" })).toHaveCount(0);
  await expect(page.getByRole("link", { name: "Hũ tiết kiệm" })).toHaveCount(0);
  await expect(page.getByText("Kế hoạch", { exact: true })).toHaveCount(0);
  await page.goto("/app/budgets");
  await expect(page.getByText("Chức năng Định mức chưa được cấp")).toBeVisible();
  const bff = await Bff.login(page.request, np);
  expect((await bff.call("GET", "/me/jars")).status).toBe(403);

  // Người có quyền: thấy nhóm Kế hoạch với hai mục
  await page.context().clearCookies();
  await login(page, d);
  await expect(page.getByRole("link", { name: "Ngân sách" }).first()).toBeVisible();
  await expect(page.getByRole("link", { name: "Hũ tiết kiệm" }).first()).toBeVisible();
});

test("@mobile Ngân sách + Hũ trên điện thoại: một cột, không tràn ngang, bấm định mức mở danh sách", async ({ page }) => {
  await login(page, d);
  await page.goto(`/app/budgets?m=${P}`);
  await expect(page.getByTestId(`budget-${D.budgets.food}`)).toContainText("132,5%");
  await noHorizontalOverflow(page);
  await page.getByTestId(`budget-${D.budgets.food}`).click();
  await expect(page.getByTestId("list-count")).toHaveText("3 giao dịch");
  await page.context().clearCookies();
  await login(page, p);
  await page.goto("/app/jars");
  await expect(page.getByTestId(`jar-${state.finP.jarId}`)).toBeVisible();
  await noHorizontalOverflow(page);
});
