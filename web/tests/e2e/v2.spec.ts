import { expect, test, type Page, type PlaywrightWorkerArgs } from "@playwright/test";
import { base, Bff, login, openAccess, reason, shot, state } from "./helpers";

const { a, b, c, h, viewer, editor } = state.users;
const ctx = (pw: PlaywrightWorkerArgs["playwright"]) => pw.request.newContext({ baseURL: base });
const vnd = (n: string | number) => Number(n).toLocaleString("vi-VN");
const sumCard = (page: Page, label: string) => page.locator("section").filter({ has: page.locator("p", { hasText: new RegExp(`^${label}$`) }) }).first();

async function noHorizontalOverflow(page: Page) {
  const [sw, cw] = await page.evaluate(() => [document.documentElement.scrollWidth, document.documentElement.clientWidth]);
  expect(sw, "không tràn ngang").toBeLessThanOrEqual(cw + 1);
}

test.describe("web V2: toàn bộ lịch sử", () => {
  test("H có 1.001 khoản / 3 năm, tháng hiện tại trống: admin chỉ xem vào thẳng tất cả thời gian, tổng trên toàn bộ, lọc rồi đặt lại, đổi người không lẫn", async ({ page, playwright }) => {
    await login(page, viewer);
    await openAccess(page, h.id);
    await expect(page.getByRole("button", { name: "Tất cả", pressed: true })).toBeVisible();
    await expect(sumCard(page, "Số giao dịch")).toContainText("1.001");
    await expect(sumCard(page, "Tổng thu")).toContainText(vnd(state.finH.income));
    await expect(sumCard(page, "Tổng chi")).toContainText(vnd(state.finH.expense));
    await expect(page.getByRole("navigation", { name: "Phân trang" })).toContainText("1–30 / 1001");
    await shot(page, "20-admin-lich-su-tat-ca");
    await page.getByRole("button", { name: "Sau →" }).click();
    await expect(page.getByRole("navigation", { name: "Phân trang" })).toContainText("31–60 / 1001");

    // Lọc tháng hiện tại (trống) → trạng thái rỗng rõ ràng → đặt lại về toàn bộ lịch sử
    await page.getByRole("button", { name: "Tháng", exact: true }).click();
    await expect(page.getByText("Không có giao dịch khớp bộ lọc")).toBeVisible();
    await page.getByRole("button", { name: "Xem toàn bộ lịch sử" }).click();
    await expect(sumCard(page, "Số giao dịch")).toContainText("1.001");

    // Phân trang phía máy chủ tới bản ghi đầu tiên: đủ 1.001 ID duy nhất, mới nhất trước, tổng giữ nguyên mọi trang
    const v = await Bff.login(await ctx(playwright), viewer);
    const acc = ((await v.call("POST", `/admin/data/users/${h.id}/access`, { body: { reason, mode: "view", module: "finance" } })).data as { accessId: string }).accessId;
    const ids = new Set<string>();
    let last: { occurredAt: string; note: string } | undefined;
    let prev = Infinity;
    for (let p = 1; p <= 11; p++) {
      const r = (await v.call("GET", `/admin/data/users/${h.id}/transactions?allTime=true&page=${p}&pageSize=100`, { accessId: acc })).data as {
        items: { id: string; occurredAt: string; note: string }[];
        totalCount: number;
        income: string;
        expense: string;
      };
      expect(r.totalCount).toBe(1001);
      expect(r.income).toBe(state.finH.income);
      expect(r.expense).toBe(state.finH.expense);
      for (const t of r.items) {
        const at = Date.parse(t.occurredAt);
        expect(at).toBeLessThanOrEqual(prev);
        prev = at;
        ids.add(t.id);
        last = t;
      }
    }
    expect(ids.size).toBe(1001);
    expect(Date.parse(last!.occurredAt)).toBe(Date.parse(state.finH.firstAt));

    // Đổi người → chọn B: không còn dữ liệu H
    await page.getByRole("button", { name: "⇄ Đổi người" }).click();
    await expect(page).toHaveURL(/\/admin\/finance$/);
    await page.getByLabel("Tìm người dùng").fill(b.username);
    await page.getByRole("link", { name: new RegExp(`@${b.username}`) }).click();
    await page.getByLabel("Mục đích truy cập").fill(reason);
    await page.getByRole("button", { name: "Mở phiên" }).click();
    await expect(page.getByTestId("owner-name")).toContainText(b.displayName);
    await expect(page.getByText("Bí mật của B").first()).toBeVisible();
    await expect(page.getByText(/^H#/)).toHaveCount(0);
    await expect(sumCard(page, "Số giao dịch")).toContainText(/^Số giao dịch\s*1$/);
  });
});

test.describe("web V2: admin xem như trang cá nhân", () => {
  test("đối chiếu song song A (cá nhân) và admin xem A cùng kỳ: thẻ, biểu đồ, chú giải, nguồn tiền, danh mục; đổi sang B không lẫn", async ({ page, browser }) => {
    const personal = await (await browser.newContext({ baseURL: base, locale: "vi-VN", timezoneId: "Asia/Ho_Chi_Minh" })).newPage();
    await login(personal, a);
    await login(page, editor);
    await openAccess(page, a.id);
    await page.getByRole("tab", { name: "Tổng quan" }).click();
    for (const label of [/Tổng số dư hiện tại/, /Thu trong kỳ/, /Chi trong kỳ/, /Chênh lệch/]) {
      const mine = personal.getByRole("button", { name: label });
      const theirs = page.getByRole("button", { name: label });
      await expect(mine).not.toContainText("…");
      await expect(theirs).toHaveText((await mine.innerText()).replace(/\s+/g, " ").trim(), { useInnerText: true });
    }
    const legend = (p: Page) => p.getByRole("list", { name: "Chú giải cơ cấu chi" });
    await expect(legend(page)).toHaveText(await legend(personal).innerText(), { useInnerText: true });
    for (const p of [page, personal]) await p.getByText("Xem bảng số liệu").click();
    const table = (p: Page) => p.locator("table").filter({ has: p.locator("caption", { hasText: "Bảng số liệu thu chi theo kỳ" }) });
    await expect(table(page)).toHaveText(await table(personal).innerText(), { useInnerText: true });
    await shot(personal, "21-ca-nhan-A-tong-quan");
    await shot(page, "22-admin-xem-A-tong-quan");

    // Nguồn tiền: số dư ban đầu + hiện tại, lưu trữ, ngoài tổng
    await personal.goto("/app/accounts");
    await page.getByRole("tab", { name: "Tài khoản / nguồn tiền" }).click();
    for (const p of [page, personal]) {
      await expect(p.getByText("Ví cũ đã lưu trữ")).toBeVisible();
      await expect(p.getByText("Không tính vào tổng")).toBeVisible();
    }
    const accList = (p: Page) => p.locator("main ul").filter({ hasText: "Ví tiền mặt" }).first();
    await expect(accList(personal)).toContainText("₫");
    await expect(accList(page)).toHaveText(await accList(personal).innerText(), { useInnerText: true });
    // Bấm nguồn đã lưu trữ → toàn bộ lịch sử của riêng nguồn đó (cả khoản năm trước)
    await page.getByRole("button", { name: "Xem lịch sử nguồn Ví cũ đã lưu trữ" }).click();
    await expect(page.getByRole("tab", { name: "Lịch sử thu chi" })).toHaveAttribute("aria-selected", "true");
    await expect(page.getByText("Khoản cũ trên ví lưu trữ").first()).toBeVisible();
    await expect(sumCard(page, "Số giao dịch")).toContainText(/1$/);

    // Danh mục: cùng số liệu kỳ
    await personal.goto("/app/categories");
    await page.getByRole("tab", { name: "Danh mục" }).click();
    const cats = (p: Page) => p.locator("section").filter({ hasText: "Danh mục chi" }).first();
    await expect(cats(personal)).toContainText("2 giao dịch");
    await expect(cats(page)).toHaveText(await cats(personal).innerText(), { useInnerText: true });

    // Đổi sang B: không còn nguồn tiền / giao dịch của A
    await page.getByRole("button", { name: "⇄ Đổi người" }).click();
    await page.getByLabel("Tìm người dùng").fill(b.username);
    await page.getByRole("link", { name: new RegExp(`@${b.username}`) }).click();
    await page.getByLabel("Mục đích truy cập").fill(reason);
    await page.getByRole("button", { name: "Mở phiên" }).click();
    await expect(page.getByText("Bí mật của B").first()).toBeVisible();
    for (const t of ["Ăn trưa A", "Ví cũ đã lưu trữ", "Quỹ riêng ngoài tổng"]) await expect(page.getByText(t)).toHaveCount(0);
    await page.getByRole("tab", { name: "Tổng quan" }).click();
    await expect(page.getByText("Quỹ riêng ngoài tổng")).toHaveCount(0);
    await personal.context().close();
  });
});

test.describe("web V2: biểu đồ", () => {
  test("C (kỳ từ ngày 15, 11 nhóm chi, tiền tỷ): nhãn luôn hiện, nhóm Khác; bấm bằng bàn phím mở đúng danh sách, tổng khớp nhãn; quay lại giữ kỳ", async ({ page }) => {
    await login(page, c);
    await expect(page.getByRole("button", { name: /Chi trong kỳ/ })).toContainText("1.869.750.000");
    const legend = page.getByRole("list", { name: "Chú giải cơ cấu chi" });
    await expect(legend.getByRole("button")).toHaveCount(8); // 7 nhóm lớn + Khác
    const other = legend.getByRole("button", { name: /^Khác/ });
    const otherText = await other.innerText();
    const otherAmount = otherText.match(/([\d.]+) ₫/)![1]!;
    // nhãn ngoài vòng tròn luôn hiện (không cần rê chuột)
    await expect(page.locator("svg[aria-label='Cơ cấu chi theo danh mục'] text", { hasText: "Khác" })).toBeVisible();
    await expect(page.locator("svg[aria-label='Thu chi theo kỳ'] text").filter({ hasText: "tỷ" }).first()).toBeVisible();
    await shot(page, "23-C-tong-quan-tien-ty");

    // Bàn phím: Tab tới dòng "Khác" rồi Enter
    await other.focus();
    await page.keyboard.press("Enter");
    await expect(page).toHaveURL(/group=other/);
    await expect(sumCard(page, "Tổng chi")).toContainText(otherAmount);
    await expect(page.getByText("Nhóm Khác")).toBeVisible();
    await page.goBack();
    await expect(page).toHaveURL(/\/app(\?m=\d{4}-\d{2})?$/);
    await expect(legend).toBeVisible();

    // Bấm cột Chi của kỳ hiện tại bằng bàn phím → danh sách chi của kỳ, tổng = nhãn
    const bar = page.locator("svg[aria-label='Thu chi theo kỳ'] g[role=button][aria-label^='Chi ']").last();
    const label = (await bar.getAttribute("aria-label"))!;
    await bar.focus();
    await page.keyboard.press("Enter");
    await expect(page).toHaveURL(/type=1/);
    await expect(sumCard(page, "Tổng chi")).toContainText(label.match(/([\d.]+) ₫/)![1]!);

    // Lát lớn nhất (danh mục tên dài) bằng bàn phím
    await page.goBack();
    const slice = page.locator("svg[aria-label='Cơ cấu chi theo danh mục'] g[role=button]").first();
    await slice.focus();
    await page.keyboard.press(" ");
    await expect(page).toHaveURL(new RegExp(`category=${state.finC.categories[0]}`));
    await expect(sumCard(page, "Tổng chi")).toContainText("1.250.000.000");
  });

  test("ảnh chụp ở 360 / 390 / 768 / 1280 / 1440 px, sáng và tối: không tràn ngang", async ({ browser }) => {
    for (const scheme of ["light", "dark"] as const)
      for (const width of [360, 390, 768, 1280, 1440]) {
        if (scheme === "dark" && ![390, 1440].includes(width)) continue;
        const context = await browser.newContext({ baseURL: base, viewport: { width, height: 900 }, colorScheme: scheme, locale: "vi-VN", timezoneId: "Asia/Ho_Chi_Minh", isMobile: width < 768, hasTouch: width < 768 });
        const page = await context.newPage();
        await login(page, c);
        await expect(page.getByRole("list", { name: "Chú giải cơ cấu chi" })).toBeVisible();
        await noHorizontalOverflow(page);
        await shot(page, `30-C-tong-quan-${width}-${scheme}`);
        await page.goto("/app/transactions?p=all");
        await expect(sumCard(page, "Số giao dịch")).toContainText("12");
        await noHorizontalOverflow(page);
        await shot(page, `31-C-lich-su-${width}-${scheme}`);
        await context.close();
      }
  });
});

test.describe("web V2: ảnh giao dịch", () => {
  test("A xem ảnh: số ảnh trên dòng, thumbnail, trình xem bàn phím (←/→/+/Esc), trả focus, thu hồi object URL khi đóng", async ({ page }) => {
    await login(page, a);
    await page.goto("/app/transactions?p=all");
    const row = page.getByRole("row", { name: /Ăn trưa A/ });
    await expect(row.getByLabel("2 ảnh")).toBeVisible();
    await row.getByRole("button", { name: /Xem chi tiết/ }).click();
    const drawer = page.getByRole("dialog", { name: "Chi tiết giao dịch" });
    const thumbs = drawer.locator("img[src^='blob:']");
    await expect(thumbs).toHaveCount(2);
    const src = await thumbs.first().getAttribute("src");
    await drawer.getByRole("button", { name: "Xem ảnh 1 / 2" }).click();
    const viewer = page.getByRole("dialog", { name: /Ảnh 1 \/ 2/ });
    await expect(viewer.locator("img")).toBeVisible();
    await shot(page, "24-anh-trinh-xem");
    await page.keyboard.press("ArrowRight");
    await expect(page.getByRole("dialog", { name: /Ảnh 2 \/ 2/ })).toBeVisible();
    await page.keyboard.press("+");
    await expect(page.getByRole("dialog", { name: /Ảnh 2 \/ 2/ })).toContainText("150%");
    await page.keyboard.press("ArrowLeft");
    await expect(page.getByRole("dialog", { name: /Ảnh 1 \/ 2/ })).toContainText("100%");
    await page.keyboard.press("Escape");
    await expect(page.getByRole("dialog", { name: /Ảnh \d \/ 2/ })).toHaveCount(0);
    await expect(drawer).toBeVisible(); // Esc chỉ đóng trình xem
    expect(await page.evaluate(() => document.activeElement?.getAttribute("aria-label"))).toBe("Xem ảnh 1 / 2");
    await shot(page, "25-anh-ngan-chi-tiet");
    await page.keyboard.press("Escape");
    await expect(drawer).toBeHidden();
    // object URL đã thu hồi khi đóng ngăn
    expect(await page.evaluate((u) => fetch(u!).then(() => true, () => false), src)).toBe(false);
  });

  test("ảnh qua BFF: đúng chủ / giao dịch / quyền / phiên, không lưu đệm, chặn truy cập chéo kể cả biết ID", async ({ playwright, page }) => {
    const [tx, img] = [state.finA.txIds[1]!, state.finA.imageIds[0]!];
    const ra = await ctx(playwright);
    await Bff.login(ra, a);
    const ok = await ra.get(`/bff/api/me/transactions/${tx}/images/${img}`);
    expect(ok.status()).toBe(200);
    expect(ok.headers()["content-type"]).toBe("image/jpeg");
    expect(ok.headers()["cache-control"]).toContain("no-store");
    expect(ok.headers()["x-content-type-options"]).toBe("nosniff");
    expect((await ok.body()).subarray(0, 3)).toEqual(Buffer.from([0xff, 0xd8, 0xff]));
    // ảnh của giao dịch khác / người khác
    expect((await ra.get(`/bff/api/me/transactions/${state.finA.txIds[0]}/images/${img}`)).status()).toBe(404);
    const rb = await ctx(playwright);
    await Bff.login(rb, b);
    expect((await rb.get(`/bff/api/me/transactions/${tx}/images/${img}`)).status()).toBe(404);

    // Admin chỉ xem (không có quyền ảnh): BFF chặn, UI báo rõ, không có cột ảnh
    const v = await Bff.login(await ctx(playwright), viewer);
    const va = ((await v.call("POST", `/admin/data/users/${a.id}/access`, { body: { reason, mode: "view", module: "finance" } })).data as { accessId: string }).accessId;
    expect((await v.call("GET", `/admin/data/users/${a.id}/transactions/${tx}/images`, { accessId: va })).status).toBe(403);
    const list = (await v.call("GET", `/admin/data/users/${a.id}/transactions?allTime=true`, { accessId: va })).data as { items: { imageCount: number | null }[] };
    expect(list.items.every((t) => t.imageCount === null)).toBe(true);

    // Admin có quyền ảnh: xem được trong phiên của A; phiên của B / phiên người khác → bị chặn
    const e = await Bff.login(await ctx(playwright), editor);
    const ea = ((await e.call("POST", `/admin/data/users/${a.id}/access`, { body: { reason, mode: "view", module: "finance" } })).data as { accessId: string }).accessId;
    const eb = ((await e.call("POST", `/admin/data/users/${b.id}/access`, { body: { reason, mode: "view", module: "finance" } })).data as { accessId: string }).accessId;
    expect(((await e.call("GET", `/admin/data/users/${a.id}/transactions/${tx}/images`, { accessId: ea })).data as unknown[]).length).toBe(2);
    const er = await ctx(playwright);
    await Bff.login(er, editor);
    const bin = await er.get(`/bff/api/admin/data/users/${a.id}/transactions/${tx}/images/${img}`, { headers: { "X-Data-Access-Id": ea } });
    expect(bin.status()).toBe(200);
    expect(bin.headers()["content-type"]).toBe("image/jpeg");
    expect((await er.get(`/bff/api/admin/data/users/${b.id}/transactions/${tx}/images/${img}`, { headers: { "X-Data-Access-Id": eb } })).status()).toBe(404);
    expect((await er.get(`/bff/api/admin/data/users/${a.id}/transactions/${tx}/images/${img}`, { headers: { "X-Data-Access-Id": eb } })).status()).toBe(403);
    expect((await er.get(`/bff/api/admin/data/users/${a.id}/transactions/${tx}/images/${img}`, { headers: { "X-Data-Access-Id": va } })).status()).toBe(403);
    expect((await er.get(`/bff/api/admin/data/users/${a.id}/transactions/${tx}/images/${img}`)).status()).toBe(403);

    // UI admin chỉ xem: ngăn chi tiết báo thiếu quyền ảnh
    await login(page, viewer);
    await openAccess(page, a.id);
    await expect(page.getByRole("columnheader", { name: "Ảnh" })).toHaveCount(0);
    await page.getByRole("row", { name: /Ăn trưa A/ }).getByRole("button", { name: /Xem chi tiết/ }).click();
    await expect(page.getByRole("dialog", { name: "Chi tiết giao dịch" })).toContainText("chưa được cấp quyền xem ảnh");
  });
});

test("@mobile tổng quan, lịch sử và trình xem ảnh trên điện thoại: biểu đồ thanh ngang có số, không tràn ngang", async ({ page }) => {
  await login(page, c);
  await expect(page.getByRole("list", { name: "Chú giải cơ cấu chi" })).toBeVisible();
  await expect(page.locator("svg[aria-label='Cơ cấu chi theo danh mục']")).toBeHidden(); // màn hẹp: chú giải thanh ngang thay vòng tròn
  await expect(page.getByRole("button", { name: /^Chi .*₫/ }).first()).toBeVisible();
  await noHorizontalOverflow(page);
  await shot(page, "26-mobile-C-tong-quan");
  await page.getByRole("button", { name: /^Khác/ }).click();
  await expect(page).toHaveURL(/group=other/);
  await noHorizontalOverflow(page);
  await page.getByRole("button", { name: /Chi C/ }).first().click();
  await expect(page.getByRole("dialog", { name: "Chi tiết giao dịch" })).toBeVisible();
  await shot(page, "27-mobile-chi-tiet");
});
