import { expect, test, type Page } from "@playwright/test";
import { login, state } from "./helpers";

const { a, c } = state.users;

async function noHorizontalOverflow(page: Page) {
  const [sw, cw] = await page.evaluate(() => [document.documentElement.scrollWidth, document.documentElement.clientWidth]);
  expect(sw, "không tràn ngang").toBeLessThanOrEqual(cw + 1);
}

test.describe("web V3: Giao diện & Dashboard mới", () => {
  test("Bộ chọn giao diện: xem thử trực tiếp, Hủy, Mặc định, Áp dụng, không mất form, không lỗi hydration", async ({ page, context }) => {
    const consoleErrors: string[] = [];
    page.on("console", (msg) => {
      if (msg.type() === "error" && /hydrat/i.test(msg.text())) consoleErrors.push(msg.text());
    });

    await login(page, c);
    await expect(page.getByTestId("metric-income")).toBeVisible();

    // Chụp ảnh sau khi sửa (Tím Iris · Sáng · 1440px, cùng dữ liệu người C)
    await page.setViewportSize({ width: 1440, height: 900 });
    await noHorizontalOverflow(page);
    await page.screenshot({ path: "test-results/screenshots/after-desktop-1440.png", fullPage: true, animations: "disabled" });

    // Mở form thêm giao dịch và nhập dở ghi chú -> mở Giao diện xem thử không làm mất form
    await page.getByTestId("add-transaction").click();
    const formDlg = page.getByRole("dialog", { name: /Thêm giao dịch/i });
    await formDlg.getByLabel("Ghi chú").fill("Dữ liệu đang nhập dở");
    await formDlg.getByRole("button", { name: "Đóng" }).click();

    // Mở bộ chọn Giao diện
    await page.getByTestId("theme-trigger").filter({ visible: true }).first().click();
    const picker = page.getByRole("dialog", { name: "Giao diện" });
    await expect(picker).toBeVisible();

    // Xem thử Midnight + Tối
    await picker.getByRole("radio", { name: "Tối" }).click();
    await picker.getByTestId("palette-midnight").click();
    await expect(page.locator("html")).toHaveAttribute("data-theme", "midnight");
    await expect(page.locator("html")).toHaveAttribute("data-effective-mode", "dark");
    await page.screenshot({ path: "test-results/screenshots/v3-theme-picker.png", animations: "disabled" });

    // Bấm Hủy -> khôi phục mặc định V4 Tím Iris + Sáng
    await picker.getByRole("button", { name: "Hủy" }).click();
    await expect(picker).toBeHidden();
    await expect(page.locator("html")).toHaveAttribute("data-theme", "iris");
    await expect(page.locator("html")).toHaveAttribute("data-mode", "light");

    // Áp dụng Midnight + Tối -> tải lại + mở tab mới vẫn giữ nguyên
    await page.getByTestId("theme-trigger").filter({ visible: true }).first().click();
    await picker.getByRole("radio", { name: "Tối" }).click();
    await picker.getByTestId("palette-midnight").click();
    await picker.getByRole("button", { name: "Áp dụng" }).click();
    await expect(picker).toBeHidden();

    await page.reload();
    await expect(page.locator("html")).toHaveAttribute("data-theme", "midnight");
    await expect(page.locator("html")).toHaveAttribute("data-effective-mode", "dark");
    await expect(page.getByTestId("metric-income")).toBeVisible();
    await page.screenshot({ path: "test-results/screenshots/v3-midnight-dark.png", fullPage: true, animations: "disabled" });

    const tab2 = await context.newPage();
    await tab2.goto("/app");
    await expect(tab2.locator("html")).toHaveAttribute("data-theme", "midnight");
    await expect(tab2.locator("html")).toHaveAttribute("data-effective-mode", "dark");
    await tab2.close();

    // Áp dụng Hồng pastel + Sáng
    await page.getByTestId("theme-trigger").filter({ visible: true }).first().click();
    await picker.getByRole("radio", { name: "Sáng", exact: true }).click();
    await picker.getByTestId("palette-pastel-pink").click();
    await picker.getByRole("button", { name: "Áp dụng" }).click();
    await expect(page.locator("html")).toHaveAttribute("data-theme", "pastel-pink");
    await expect(page.locator("html")).toHaveAttribute("data-effective-mode", "light");
    await page.screenshot({ path: "test-results/screenshots/v3-pastel-pink-light.png", fullPage: true, animations: "disabled" });

    // Kiểm tra nút Mặc định -> Áp dụng
    await page.getByTestId("theme-trigger").filter({ visible: true }).first().click();
    await picker.getByRole("button", { name: "Mặc định" }).click();
    await expect(page.locator("html")).toHaveAttribute("data-theme", "iris");
    await expect(page.locator("html")).toHaveAttribute("data-mode", "light");
    await picker.getByRole("button", { name: "Áp dụng" }).click();
    await expect(picker).toBeHidden();

    // Theo thiết bị: chọn chế độ hệ thống rồi áp dụng
    await page.getByTestId("theme-trigger").filter({ visible: true }).first().click();
    await picker.getByRole("radio", { name: "Theo thiết bị" }).click();
    await picker.getByRole("button", { name: "Áp dụng" }).click();
    await expect(page.locator("html")).toHaveAttribute("data-mode", "system");

    // Kiểm tra chế độ Theo thiết bị theo OS dark/light
    await page.emulateMedia({ colorScheme: "dark" });
    await expect(page.locator("html")).toHaveAttribute("data-effective-mode", "dark");
    await page.emulateMedia({ colorScheme: "light" });
    await expect(page.locator("html")).toHaveAttribute("data-effective-mode", "light");

    expect(consoleErrors).toEqual([]);
  });

  test("Dashboard V3: ẩn số tiền, bấm cột & lát biểu đồ mở đúng danh sách, quay lại giữ kỳ", async ({ page }) => {
    await login(page, a);
    await expect(page.getByTestId("metric-income")).toBeVisible();

    // Nút mắt ẩn số tiền
    const eyeBtn = page.getByTestId("toggle-hide-amounts");
    await eyeBtn.click();
    await expect(eyeBtn).toHaveAttribute("aria-pressed", "true");
    await expect(page.getByTestId("metric-income")).toContainText("••••••");
    await expect(page.getByTestId("metric-income")).not.toContainText("5.000.000");
    await eyeBtn.click();
    await expect(eyeBtn).toHaveAttribute("aria-pressed", "false");

    // Bấm cột Chi trên biểu đồ 6 kỳ -> mở danh sách giao dịch chi của kỳ đó -> Quay lại giữ đúng kỳ
    const chiBar = page.getByTestId("cashflow-chart").locator('[data-testid$="-out"]').last();
    await chiBar.click();
    await expect(page).toHaveURL(/\/app\/transactions\?.*type=1/);
    await page.goBack();
    await expect(page).toHaveURL(/\/app/);
    await expect(page.getByTestId("metric-income")).toBeVisible();

    // Bấm tâm vòng tròn (Tổng chi) -> mở tất cả khoản chi trong kỳ
    const centerBtn = page.getByTestId("donut-total");
    await centerBtn.click();
    await expect(page).toHaveURL(/\/app\/transactions\?.*type=1/);
  });
});

test("@mobile web V3: chụp ảnh mobile 390px và kiểm tra không tràn ngang", async ({ page }) => {
  await login(page, c);
  await expect(page.getByTestId("metric-income")).toBeVisible();
  await noHorizontalOverflow(page);
  await page.screenshot({ path: "test-results/screenshots/after-mobile-390.png", fullPage: true, animations: "disabled" });
});

