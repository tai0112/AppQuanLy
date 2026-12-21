import { expect, test, type Page } from "@playwright/test";
import { readFileSync } from "node:fs";
import { login, shot, state } from "./helpers";

const { c, d, fx, h } = state.users;
const D = state.finD;
const P = D.periodKey;
const catId = (name: string) => D.categories.find((x) => x.name === name)!.id;
const accId = (name: string) => D.accounts.find((x) => x.name === name)!.id;
const Y = Number(P.slice(0, 4));

async function noHorizontalOverflow(page: Page) {
  const [sw, cw] = await page.evaluate(() => [document.documentElement.scrollWidth, document.documentElement.clientWidth]);
  expect(sw, "không tràn ngang").toBeLessThanOrEqual(cw + 1);
}

test.describe("web V4: số liệu mẫu tháng 12 (ngày tương đối)", () => {
  test("Tổng quan: thu 18.500.000, chi 10.200.000, còn lại 8.300.000; bấm Chi → 9 khoản; bấm Ăn uống → 3 khoản 2.650.000; Quay lại giữ kỳ", async ({ page }) => {
    await login(page, d);
    await page.goto(`/app?m=${P}`);
    await expect(page.getByTestId("metric-income")).toContainText("18.500.000");
    await expect(page.getByTestId("metric-expense")).toContainText("10.200.000");
    await expect(page.getByTestId("metric-net")).toContainText("8.300.000");
    await expect(page.getByTestId("metric-net")).toContainText("Còn lại");
    await expect(page.getByTestId("hero-balance")).toContainText("34.480.000");
    await expect(page.getByTestId("sources-total")).toContainText("34.480.000");
    await expect(page.getByTestId("donut-total")).toContainText("10,2 tr");
    // Số liệu luôn hiện, không cần rê chuột: số trên đầu cột + % trong chú giải
    await expect(page.getByTestId("cashflow-chart")).toContainText("18,5");
    await expect(page.getByTestId(`slice-${catId("Ăn uống")}`)).toContainText("26%");
    await noHorizontalOverflow(page);

    await page.getByTestId("metric-expense").click();
    await expect(page).toHaveURL(/\/app\/transactions\?.*type=1/);
    await expect(page.getByTestId("list-count")).toHaveText("9 giao dịch");
    await expect(page.getByTestId("list-expense")).toContainText("10.200.000");
    await expect(page.getByTestId("active-filters")).toContainText("Chi");
    await page.getByTestId("list-back").click();
    await expect(page).toHaveURL(new RegExp(`/app\\?m=${P}$`));

    await page.getByTestId(`slice-${catId("Ăn uống")}`).click();
    await expect(page.getByTestId("list-count")).toHaveText("3 giao dịch");
    await expect(page.getByTestId("list-expense")).toContainText("2.650.000");
    await expect(page.getByTestId("active-filters")).toContainText("Danh mục: Ăn uống");
    await expect(page.getByTestId("txn-row")).toHaveCount(3);
    await shot(page, "v4-list-an-uong");
    await page.getByTestId("list-back").click();
    await expect(page).toHaveURL(new RegExp(`/app\\?m=${P}$`));

    // Còn lại → thu & chi không gồm chuyển khoản
    await page.getByTestId("metric-net").click();
    await expect(page).toHaveURL(/nt=1/);
    await expect(page.getByTestId("list-count")).toHaveText("11 giao dịch");
    await expect(page.getByTestId("list-net")).toContainText("8.300.000");
  });

  test("Phân tích: 6 biểu đồ từ dữ liệu máy chủ (tuần 7 ngày, nguồn tiền, tỷ lệ còn lại); chart → danh sách → Quay lại giữ cuộn", async ({ page }) => {
    await page.setViewportSize({ width: 1100, height: 700 });
    await login(page, d);
    await page.goto(`/app/analysis?m=${P}`);
    const wk = (day: number) => page.getByTestId(`week-${P}-${String(day).padStart(2, "0")}`);
    await expect(wk(1)).toContainText("Ngày 1 – 7");
    await expect(wk(1)).toContainText("4.900.000");
    await expect(wk(8)).toContainText("3.410.000");
    await expect(wk(15)).toContainText("1.890.000");
    await expect(page.getByTestId(`acc-${accId("Vietcombank")}`)).toContainText("8.645.000");
    await expect(page.getByTestId(`acc-${accId("Tiền mặt")}`)).toContainText("895.000");
    await expect(page.getByTestId(`acc-${accId("Ví MoMo")}`)).toContainText("660.000");
    await expect(page.getByTestId(`ratio-${P}`)).toContainText("44,9%");
    await expect(page.getByTestId("missing-fx")).toHaveCount(0);
    await noHorizontalOverflow(page);
    await shot(page, "v4-phan-tich");

    // Cuộn tới thẻ tuần, bấm tuần 8–14 → danh sách chi đúng khoảng ngày → Quay lại: đúng trang + vị trí cuộn
    await page.evaluate(() => window.scrollTo(0, 420));
    await expect.poll(() => page.evaluate(() => window.scrollY)).toBeGreaterThan(300);
    const y = await page.evaluate(() => window.scrollY);
    expect(y).toBeGreaterThan(100);
    await wk(8).click();
    await expect(page).toHaveURL(/\/app\/transactions\?.*type=1/);
    await expect(page.getByTestId("list-expense")).toContainText("3.410.000");
    await page.getByTestId("list-back").click();
    await expect(page).toHaveURL(new RegExp(`/app/analysis\\?m=${P}$`));
    await expect(wk(8)).toBeVisible();
    await expect.poll(() => page.evaluate(() => window.scrollY)).toBeGreaterThan(y - 60);

    // Nguồn tiền → danh sách chi của nguồn đó
    await page.getByTestId(`acc-${accId("Vietcombank")}`).click();
    await expect(page.getByTestId("list-expense")).toContainText("8.645.000");
    await expect(page.getByTestId("active-filters")).toContainText("Nguồn: Vietcombank");

    // Mắt ẩn số: ẩn cả số tiền và %
    await page.goto(`/app/analysis?m=${P}`);
    await page.getByTestId("toggle-hide-amounts").first().click();
    await expect(wk(1)).not.toContainText(/\d{3}\.\d{3}/);
    await expect(page.getByTestId(`ratio-${P}`)).not.toContainText("%");
    await page.getByTestId("toggle-hide-amounts").first().click();
  });

  test("đầu năm: kỳ tháng 1 → biểu đồ 6 kỳ đi qua năm trước (T8/.. → T1/..), tuần bắt đầu ngày 1", async ({ page }) => {
    await login(page, d);
    await page.goto(`/app/analysis?m=${Y}-01`);
    const chart = page.getByTestId("cashflow-chart");
    await expect(chart.getByTestId(`bar-${Y - 1}-12-out`)).toBeVisible();
    await expect(chart.getByTestId(`bar-${Y}-01-out`)).toBeVisible();
    await expect(chart.getByTestId(`bar-${Y - 1}-08-in`)).toBeVisible();
    await expect(chart).toContainText(`T1/${String(Y).slice(2)}`);
    await expect(chart).toContainText(`T12/${String(Y - 1).slice(2)}`);
    await expect(page.getByTestId(`week-${Y}-01-01`)).toContainText("Ngày 1 – 7");
    await expect(page.getByTestId(`ratio-${Y - 1}-12`)).toBeVisible();
  });
});

test("kỳ bắt đầu ngày 15 (C): tuần tính từ ngày 15, tuần cuối sang tháng sau", async ({ page }) => {
  await login(page, c);
  await page.goto("/app/analysis");
  const weeks = page.locator('[data-testid^="week-"]');
  await expect(weeks.first()).toBeVisible();
  expect(await weeks.first().getAttribute("data-testid")).toMatch(/^week-\d{4}-\d{2}-15$/);
  await expect(weeks.first()).toContainText(/^15\/(\d+) – 21\/\1/);
  await expect(weeks.last()).toContainText(/\d+\/\d+ – 14\/\d+/);
  await noHorizontalOverflow(page);
});

test("thiếu tỷ giá + không có thu (FX): cảnh báo rõ, tỷ lệ còn lại 'Chưa có thu', thẻ Chi vượt thu", async ({ page }) => {
  await login(page, fx);
  await expect(page.getByTestId("metric-net")).toContainText("Chi vượt thu");
  await expect(page.getByTestId("metric-income")).toContainText("0 ₫");
  await page.goto("/app/analysis");
  await expect(page.getByTestId("missing-fx")).toContainText("USD");
  await expect(page.locator('[data-testid^="ratio-"]').first()).toContainText("Chưa có thu");
});

test("nhiều trang (H, 1.001 khoản): tổng trên toàn bộ, CSV gồm mọi trang, có BOM và chặn công thức", async ({ page }) => {
  await login(page, h);
  await page.goto("/app/transactions?p=all");
  await expect(page.getByTestId("list-count")).toHaveText("1.001 giao dịch");
  await expect(page.getByTestId("txn-row")).toHaveCount(30);
  const [dl] = await Promise.all([page.waitForEvent("download"), page.getByTestId("export-csv").click()]);
  const csv = readFileSync((await dl.path())!, "utf8");
  expect(csv.charCodeAt(0)).toBe(0xfeff);
  const lines = csv.slice(1).split("\r\n");
  expect(lines).toHaveLength(1002); // tiêu đề + 1.001 dòng
  expect(csv).toContain('"H#0"');
  expect(csv).toContain('"H#1000"');
  expect(lines.slice(1).every((l) => !/^"[=+\-@]/.test(l))).toBe(true);
});

test("@mobile V4 trên điện thoại: thanh dưới theo quyền, biểu đồ thanh ngang có số, mở danh sách và quay lại", async ({ page }) => {
  await login(page, d);
  await page.goto(`/app?m=${P}`);
  const foot = page.getByRole("navigation", { name: "Điều hướng nhanh" });
  await expect(foot).toBeVisible();
  for (const t of ["Trang chủ", "Giao dịch", "Phân tích", "Tài khoản", "Menu"]) await expect(foot).toContainText(t);
  await expect(page.getByTestId("cashflow-chart")).toContainText("10,2");
  await noHorizontalOverflow(page);
  await page.getByTestId(`slice-${catId("Ăn uống")}`).click();
  await expect(page.getByTestId("list-count")).toHaveText("3 giao dịch");
  await noHorizontalOverflow(page);
  await page.getByTestId("list-back").click();
  await expect(page).toHaveURL(new RegExp(`/app\\?m=${P}$`));
  await foot.getByText("Phân tích").click();
  await expect(page).toHaveURL(/\/app\/analysis/);
  await noHorizontalOverflow(page);
});
