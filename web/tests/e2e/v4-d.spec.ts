import { expect, test, type BrowserContext, type Page } from "@playwright/test";
import { mkdirSync } from "node:fs";
import path from "node:path";
import { base, Bff, login, openAccess, reason, shot, state } from "./helpers";

// Web V4 đợt D: quản trị + màn phụ, bảo toàn dữ liệu khi đổi người / hết phiên, ma trận độ rộng × giao diện, các chỗ hở của đợt C.
const { a, b, d, fx, viewer, planadmin, np, bj, big, c } = state.users;
const D = state.finD;
const P = D.periodKey;
const X = state.finX;
const SHOTS = path.join(__dirname, "../../../docs/web/v4-screens/after");
mkdirSync(SHOTS, { recursive: true });
const docShot = (page: Page, name: string, fullPage = true) => page.screenshot({ path: path.join(SHOTS, `${name}.png`), fullPage, animations: "disabled" });

const WIDTHS: { w: number; h: number }[] = [
  { w: 390, h: 844 },
  { w: 768, h: 1024 },
  { w: 1100, h: 800 },
  { w: 1366, h: 768 },
  { w: 1440, h: 900 },
];
const PALETTES = ["iris", "turquoise", "midnight", "pastel-pink", "ocean"] as const;

async function setTheme(ctx: BrowserContext, palette: string, mode: "light" | "dark") {
  await ctx.addCookies([{ name: "lt_theme_v3", value: encodeURIComponent(`v1|${palette}|${mode}`), url: base }]);
}

/**
 * Lỗi bố cục: tràn ngang trang, số tiền / nhãn số chồng lên nhau, nút bị cắt ra ngoài màn hình hoặc bị phần tử khác che (điểm giữa).
 */
async function layoutIssues(page: Page): Promise<string[]> {
  return page.evaluate(() => {
    const out: string[] = [];
    const de = document.documentElement;
    if (de.scrollWidth > de.clientWidth + 1) out.push(`tràn ngang ${de.scrollWidth} > ${de.clientWidth}`);
    const vis = (el: Element) => {
      const r = el.getBoundingClientRect();
      const st = getComputedStyle(el);
      return r.width > 0 && r.height > 0 && st.visibility !== "hidden" && st.display !== "none" && Number(st.opacity) > 0.05;
    };
    const nums = [...document.querySelectorAll(".money, .v4-metric b, .v4-big, .v4-item strong, [data-testid^='list-'] , .v4-barrow b")].filter(vis);
    const inScrollBox = (el: Element) => {
      for (let p = el.parentElement; p; p = p.parentElement) {
        const o = getComputedStyle(p).overflowX;
        if (o === "auto" || o === "scroll") return true;
      }
      return false;
    };
    for (let i = 0; i < nums.length; i++)
      for (let j = i + 1; j < nums.length; j++) {
        const x = nums[i]!;
        const y = nums[j]!;
        if (x.contains(y) || y.contains(x)) continue;
        const r1 = x.getBoundingClientRect();
        const r2 = y.getBoundingClientRect();
        const w = Math.min(r1.right, r2.right) - Math.max(r1.left, r2.left);
        const h = Math.min(r1.bottom, r2.bottom) - Math.max(r1.top, r2.top);
        if (w > 2 && h > 2) out.push(`chồng số: "${x.textContent?.trim().slice(0, 30)}" × "${y.textContent?.trim().slice(0, 30)}"`);
      }
    // Chữ số bị cắt (ô số nhỏ hơn nội dung mà không xuống dòng)
    for (const el of nums) {
      const st = getComputedStyle(el);
      if ((st.overflow === "hidden" || st.textOverflow === "ellipsis") && el.scrollWidth > el.clientWidth + 1) out.push(`số bị cắt: "${el.textContent?.trim().slice(0, 30)}"`);
    }
    const W = window.innerWidth;
    for (const btn of document.querySelectorAll("main button, main a[href], header button, .v4-header button")) {
      if (!vis(btn) || inScrollBox(btn)) continue;
      const r = btn.getBoundingClientRect();
      if (r.right > W + 1 || r.left < -1) out.push(`nút ra ngoài màn hình: "${(btn.getAttribute("aria-label") ?? btn.textContent ?? "").trim().slice(0, 30)}" (${Math.round(r.left)}–${Math.round(r.right)} / ${W})`);
    }
    return out;
  });
}

/** Tương phản WCAG của chữ chính / số / điều hướng / nút chính trên nền thật (bỏ qua nền gradient / ảnh). */
async function contrastIssues(page: Page): Promise<string[]> {
  return page.evaluate(() => {
    const parse = (c: string) => {
      const m = c.match(/rgba?\(([^)]+)\)/);
      if (!m) return null;
      const p = m[1]!.split(/[ ,/]+/).filter(Boolean).map(Number);
      return { r: p[0]!, g: p[1]!, b: p[2]!, a: p.length > 3 ? p[3]! : 1 };
    };
    const lum = ({ r, g, b }: { r: number; g: number; b: number }) => {
      const f = (v: number) => {
        const s = v / 255;
        return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
      };
      return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b);
    };
    const bgOf = (el: Element): { r: number; g: number; b: number } | null => {
      for (let e: Element | null = el; e; e = e.parentElement) {
        const st = getComputedStyle(e);
        if (st.backgroundImage && st.backgroundImage !== "none") return null;
        const c = parse(st.backgroundColor);
        if (c && c.a > 0.9) return c;
      }
      return { r: 255, g: 255, b: 255 };
    };
    const out: string[] = [];
    const sel = "main h1, main h2, main p, main small, .v4-item b, .v4-item strong, .v4-metric b, .v4-nav, .v4-btn-primary, .text-expense, .text-income, .v4-link, .text-muted";
    const seen = new Set<string>();
    for (const el of document.querySelectorAll(sel)) {
      const r = el.getBoundingClientRect();
      if (!r.width || !r.height || !(el.textContent ?? "").trim()) continue;
      if (el.closest("[aria-hidden='true'], .masked-shape, svg")) continue;
      const st = getComputedStyle(el);
      if (Number(st.opacity) < 0.5) continue;
      const fg = parse(st.color);
      const bg = bgOf(el);
      if (!fg || !bg) continue;
      const l1 = lum(fg);
      const l2 = lum(bg);
      const ratio = (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
      const size = parseFloat(st.fontSize);
      const bold = Number(st.fontWeight) >= 600;
      const need = size >= 18.5 || (bold && size >= 14) ? 3 : 4.5;
      if (ratio + 0.05 < need) {
        const key = `${el.className}|${st.color}|${(el.textContent ?? "").trim().slice(0, 18)}`;
        if (seen.has(key)) continue;
        seen.add(key);
        out.push(`${ratio.toFixed(2)} < ${need}: <${el.tagName.toLowerCase()} class="${String(el.className).slice(0, 40)}"> "${(el.textContent ?? "").trim().slice(0, 24)}"`);
      }
    }
    return out.slice(0, 12);
  });
}

// ------------------------------------------------------------------ Chỗ hở đợt C

test("chỉ có quyền Định mức + Hũ (BJ): Ngân sách và Hũ tải được mà KHÔNG gọi lookups của Giao dịch; dòng định mức chỉ đọc", async ({ page }) => {
  const calls: string[] = [];
  page.on("request", (r) => {
    if (r.url().includes("/bff/api/")) calls.push(new URL(r.url()).pathname);
  });
  await login(page, bj);
  // Trang đầu theo quyền: không có Giao dịch → vào thẳng Ngân sách (không mở Tổng quan)
  await expect(page).toHaveURL(/\/app\/budgets$/);
  await page.goto("/app");
  await expect(page).toHaveURL(/\/app\/budgets$/);
  const row = page.getByTestId(`budget-${X.bjBudgetId}`);
  await expect(row).toContainText("250.000 ₫ / 1.000.000 ₫");
  await expect(row).toContainText("25%");
  // Không có quyền Giao dịch → không mở danh sách (không phải nút), không có liên kết sang Giao dịch
  expect(await row.evaluate((el) => el.tagName)).toBe("DIV");
  await expect(page.getByTestId("top-expense").first()).toContainText("Chi BJ");
  expect(await page.getByTestId("top-expense").first().evaluate((el) => el.tagName)).toBe("DIV");
  await page.goto("/app/jars");
  await expect(page.getByTestId(`jar-balance-${X.bjJarId}`)).toHaveText("0 ₫");
  expect(calls.filter((p) => p.endsWith("/me/finance/lookups") || p.includes("/me/transactions"))).toEqual([]);
  expect(calls).toContain("/bff/api/me/finance/budgets/lookups");
  expect(calls).toContain("/bff/api/me/jars/lookups");
  // BFF vẫn chặn dữ liệu Giao dịch
  const api = await Bff.login(page.request, bj);
  expect((await api.call("GET", "/me/finance/lookups")).status).toBe(403);
  expect((await api.call("GET", "/me/transactions")).status).toBe(403);
  expect((await api.call("GET", "/me/finance/budgets/lookups")).status).toBe(200);
  // Menu: chỉ nhóm Kế hoạch (không có Tổng quan / Giao dịch)
  const nav = page.getByRole("navigation", { name: "Chức năng" });
  await expect(nav.getByRole("link", { name: "Ngân sách" })).toBeVisible();
  await expect(nav.getByRole("link", { name: "Giao dịch" })).toHaveCount(0);
});

test("thiếu tỷ giá (FX): định mức vượt ở ≥ 100%; danh sách mở từ định mức có tổng = 'Đã chi' của thẻ và gắn nhãn khoản bị loại", async ({ page }) => {
  await login(page, fx);
  await page.goto("/app/budgets");
  const row = page.getByTestId(`budget-${X.fxBudgetId}`);
  await expect(row).toContainText("500.000 ₫ / 400.000 ₫");
  await expect(row).toContainText("125%");
  await expect(row).toContainText("1 khoản thiếu tỷ giá");
  await expect(row.locator("b.text-expense")).toBeVisible();
  await row.click();
  await expect(page).toHaveURL(/bud=1/);
  await expect(page.getByTestId("list-count")).toHaveText("2 giao dịch");
  await expect(page.getByTestId("list-expense")).toHaveText("Chi tính vào hạn mức 500.000 ₫");
  await expect(page.getByTestId("list-missing-fx")).toContainText("1 khoản thiếu tỷ giá USD");
  await expect(page.getByTestId("active-filters")).toContainText("Khoản chi tính vào hạn mức");
  const usd = page.getByTestId("txn-row").filter({ hasText: "Chi USD" });
  await expect(usd.getByTestId("rate-missing")).toHaveText("Thiếu tỷ giá");
  await expect(page.getByTestId("txn-row").filter({ hasText: "Chi VND" }).getByTestId("rate-missing")).toHaveCount(0);
  // Đổi bộ lọc thủ công → về tổng thường (số gốc như app), vẫn giải thích
  await page.getByLabel("Loại").first().selectOption("");
  await expect(page).not.toHaveURL(/bud=1/);
  await expect(page.getByTestId("list-expense")).toHaveText("Chi 500.020 ₫");
  await expect(page.getByTestId("list-missing-fx")).toContainText("nếu bỏ các khoản này: Chi 500.000 ₫");
});

// ------------------------------------------------------------------ Quản trị: banner, tab theo quyền + dữ liệu

test("quản trị: banner luôn ghi người đang xem + chế độ + Thoát; mặc định Lịch sử thu chi toàn thời gian; tab theo quyền và dữ liệu", async ({ page }) => {
  await login(page, planadmin);
  await openAccess(page, d.id);
  const banner = page.getByTestId("admin-banner");
  await expect(banner).toContainText(`Đang xem ${d.displayName}`);
  await expect(page.getByTestId("admin-mode")).toContainText("Chỉ xem");
  await expect(page.getByTestId("admin-exit")).toBeVisible();
  await expect(page.getByTestId("active-filters")).toContainText("Tất cả thời gian");
  const tabs = page.getByTestId("data-tabs");
  // D có giao dịch + định mức, không có hũ
  await expect(tabs.getByRole("tab", { name: "Phân tích" })).toBeVisible();
  await expect(tabs.getByRole("tab", { name: "Ngân sách" })).toBeVisible();
  await expect(tabs.getByRole("tab", { name: "Hũ tiết kiệm" })).toHaveCount(0);
  // Tổng quan V4 của người đang xem
  await tabs.getByRole("tab", { name: "Tổng quan" }).click();
  await expect(page.getByTestId("metric-income")).toBeVisible();
  // Banner vẫn thấy khi cuộn xuống
  await page.mouse.wheel(0, 2000);
  await expect(banner).toBeInViewport();
  // Thoát → đóng phiên, về chọn người
  await page.getByTestId("admin-exit").click();
  await expect(page).toHaveURL(/\/admin\/finance$/);
  await expect(page.getByRole("heading", { name: "Chọn người dùng" })).toBeVisible();

  // Người dùng không có dữ liệu (NP): không có Phân tích / Ngân sách / Hũ, các tab còn lại không lỗi
  await openAccess(page, np.id);
  await expect(page.getByTestId("data-tabs")).not.toHaveAttribute("aria-busy", "true");
  await expect(tabs.getByRole("tab", { name: "Phân tích" })).toHaveCount(0);
  await expect(tabs.getByRole("tab", { name: "Ngân sách" })).toHaveCount(0);
  await expect(tabs.getByRole("tab", { name: "Hũ tiết kiệm" })).toHaveCount(0);
  await expect(page.getByText("Chưa có giao dịch nào")).toBeVisible();
  await tabs.getByRole("tab", { name: "Tổng quan" }).click();
  await expect(page.getByTestId("metric-income")).toContainText("0");
  await tabs.getByRole("tab", { name: "Tài khoản / nguồn tiền" }).click();
  await expect(page.locator("main")).not.toContainText("Có lỗi xảy ra");
});

test("ít quyền (chỉ xem): không có tab Kế hoạch, không có ảnh / nút ghi, API chặn đường đọc Kế hoạch", async ({ page }) => {
  await login(page, viewer);
  await openAccess(page, d.id);
  const tabs = page.getByTestId("data-tabs");
  await expect(tabs.getByRole("tab", { name: "Phân tích" })).toBeVisible();
  await expect(tabs.getByRole("tab", { name: "Ngân sách" })).toHaveCount(0);
  await expect(page.getByTestId("add-transaction")).toHaveCount(0);
  await expect(page.getByLabel("Có ảnh")).toHaveCount(0);
  await page.getByTestId("txn-row").filter({ hasText: "Bữa trưa văn phòng" }).first().click();
  const detail = page.getByRole("dialog", { name: "Chi tiết giao dịch" });
  await expect(detail).toBeVisible();
  await expect(detail.locator("img")).toHaveCount(0);
  await page.keyboard.press("Escape");
  const api = await Bff.login(page.request, viewer);
  const open = await api.call("POST", `/admin/data/users/${d.id}/access`, { body: { reason, mode: "view", module: "finance" } });
  const id = (open.data as { accessId: string }).accessId;
  expect((await api.call("GET", `/admin/data/users/${d.id}/finance/budgets`, { accessId: id })).status).toBe(403);
  const av = await api.call("GET", `/admin/data/users/${d.id}/finance/availability`, { accessId: id });
  expect(av.status).toBe(200);
  expect(av.json?.data).toMatchObject({ budgetCount: null, jarCount: null });
  expect((await api.call("GET", `/admin/data/users/${d.id}/finance/availability`)).status).toBe(403); // không phiên
});

// ------------------------------------------------------------------ Bảo toàn dữ liệu

test("đổi A → B khi phản hồi của A đến muộn: không có dữ liệu A nào xuất hiện ở B (danh sách, tổng, banner)", async ({ page }) => {
  await login(page, viewer);
  let delayed = 0;
  // Trì hoãn MỌI phản hồi dữ liệu của A 4 giây
  await page.route(new RegExp(`/bff/api/admin/data/users/${a.id}/(transactions|finance)`), async (route) => {
    delayed++;
    await new Promise((r) => setTimeout(r, 4_000));
    await route.continue().catch(() => undefined);
  });
  await page.goto(`/admin/users/${a.id}/data`);
  await page.getByLabel("Mục đích truy cập").fill(reason);
  await page.getByRole("button", { name: "Mở phiên" }).click();
  await expect(page.getByRole("tab", { name: "Lịch sử thu chi" })).toHaveAttribute("aria-selected", "true");
  await expect.poll(() => delayed).toBeGreaterThan(0);
  // Đổi người ngay khi yêu cầu của A còn treo
  await page.getByRole("button", { name: "⇄ Đổi người" }).click();
  await page.getByLabel("Tìm người dùng").fill(b.username);
  await page.getByRole("link", { name: new RegExp(`@${b.username}`) }).click();
  await page.getByLabel("Mục đích truy cập").fill(reason);
  await page.getByRole("button", { name: "Mở phiên" }).click();
  await expect(page.getByTestId("owner-name")).toContainText(b.displayName);
  await expect(page.getByText("Bí mật của B").first()).toBeVisible();
  // Chờ quá thời gian trì hoãn: phản hồi muộn của A không được hiện
  await page.waitForTimeout(4_500);
  const main = page.locator("main");
  for (const t of ["Ăn trưa A", "Cà phê A", "Lương tháng", a.displayName]) await expect(main).not.toContainText(t);
  await expect(page.getByTestId("list-count")).toHaveText("1 giao dịch");
  await page.getByRole("tab", { name: "Tổng quan" }).click();
  await expect(page.getByTestId("metric-expense")).toContainText("777.000");
  await expect(page.getByTestId("metric-income")).not.toContainText("5.000.000");
  // Không còn cache của A sau khi đổi người: quay lại A cần mở phiên mới
  await page.unroute(new RegExp(`/bff/api/admin/data/users/${a.id}/`));
  await page.goto(`/admin/users/${a.id}/data`);
  await expect(page.getByLabel("Mục đích truy cập")).toBeVisible();
  await expect(page.getByTestId("txn-row")).toHaveCount(0);
});

test("hết phiên giữa chừng (API trả ACCESS_REQUIRED): dữ liệu và form của người đang xem bị dọn, yêu cầu mở lại", async ({ page }) => {
  await login(page, viewer);
  await openAccess(page, a.id);
  await expect(page.getByText("Ăn trưa A").first()).toBeVisible();
  // Thu hồi phía máy chủ: route trả ACCESS_REQUIRED cho yêu cầu tiếp theo (mô phỏng phiên hết hạn đúng như API trả về)
  await page.route(new RegExp(`/bff/api/admin/data/users/${a.id}/`), (route) =>
    route.fulfill({ status: 403, contentType: "application/json", body: JSON.stringify({ success: false, data: null, error: { code: "ACCESS_REQUIRED", message: "Phiên truy cập đã hết hạn" } }) }),
  );
  await page.getByRole("tab", { name: "Tổng quan" }).click();
  await expect(page.getByRole("status").filter({ hasText: "Phiên truy cập đã hết hạn hoặc bị đóng" })).toBeVisible();
  await expect(page.getByLabel("Mục đích truy cập")).toBeVisible();
  await expect(page.getByText("Ăn trưa A")).toHaveCount(0);
  await expect(page.getByTestId("admin-mode")).toContainText("Chưa mở phiên");
});

test("hết hạn theo đồng hồ (30 phút) khi tab ẩn rồi hiện lại: tự đóng phiên, không còn dữ liệu", async ({ page }) => {
  await page.clock.install();
  await login(page, viewer);
  await openAccess(page, a.id);
  await expect(page.getByText("Ăn trưa A").first()).toBeVisible();
  await page.clock.fastForward("31:00");
  await page.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
  await expect(page.getByRole("status").filter({ hasText: "Phiên truy cập đã hết hạn" })).toBeVisible();
  await expect(page.getByText("Ăn trưa A")).toHaveCount(0);
});

// ------------------------------------------------------------------ Ma trận §5

test("ma trận độ rộng 390 / 768 / 1100 / 1366×768 / 1440: các màn cá nhân + quản trị không tràn, không chồng số, không mất nút", async ({ page }) => {
  test.setTimeout(240_000);
  await login(page, d);
  const pages = [`/app?m=${P}`, `/app/analysis?m=${P}`, `/app/transactions?p=${P}`, `/app/accounts?m=${P}`, `/app/categories?m=${P}`, `/app/budgets?m=${P}`, "/app/history"];
  const problems: string[] = [];
  for (const { w, h } of WIDTHS) {
    await page.setViewportSize({ width: w, height: h });
    for (const url of pages) {
      await page.goto(url);
      await page.locator("main section.panel").first().waitFor();
      await page.waitForLoadState("networkidle");
      for (const p of await layoutIssues(page)) problems.push(`${w}px ${url}: ${p}`);
    }
  }
  expect(problems).toEqual([]);
});

test("ma trận quản trị (Tổng quan / Phân tích / Ngân sách của D) ở 390 / 768 / 1100 / 1366 / 1440", async ({ page }) => {
  test.setTimeout(180_000);
  await login(page, planadmin);
  await openAccess(page, d.id);
  const problems: string[] = [];
  for (const { w, h } of WIDTHS) {
    await page.setViewportSize({ width: w, height: h });
    for (const t of ["Lịch sử thu chi", "Tổng quan", "Phân tích", "Ngân sách"]) {
      await page.getByRole("tab", { name: t }).click();
      await page.locator("[role=tabpanel] section.panel").first().waitFor();
      await page.waitForLoadState("networkidle");
      for (const p of await layoutIssues(page)) problems.push(`${w}px admin ${t}: ${p}`);
    }
  }
  expect(problems).toEqual([]);
});

test("5 bảng màu × sáng / tối: tương phản chữ, số, menu và nút chính đạt WCAG; không tràn", async ({ browser }) => {
  test.setTimeout(240_000);
  const problems: string[] = [];
  for (const palette of PALETTES)
    for (const mode of ["light", "dark"] as const) {
      const ctx = await browser.newContext({ viewport: { width: 1366, height: 768 }, locale: "vi-VN", timezoneId: "Asia/Ho_Chi_Minh" });
      await setTheme(ctx, palette, mode);
      const page = await ctx.newPage();
      await login(page, d);
      for (const url of [`/app?m=${P}`, `/app/analysis?m=${P}`, `/app/budgets?m=${P}`]) {
        await page.goto(url);
        await page.locator("main section.panel").first().waitFor();
        await page.waitForLoadState("networkidle");
        expect(await page.evaluate(() => document.documentElement.getAttribute("data-effective-mode"))).toBe(mode);
        expect(await page.evaluate(() => document.documentElement.getAttribute("data-theme"))).toBe(palette);
        for (const p of await contrastIssues(page)) problems.push(`${palette}/${mode} ${url}: ${p}`);
        for (const p of await layoutIssues(page)) problems.push(`${palette}/${mode} ${url}: ${p}`);
      }
      if (palette === "midnight" && mode === "dark") await docShot(page, "web-matrix-midnight-dark-budgets-1366");
      if (palette === "pastel-pink" && mode === "light") {
        await page.goto(`/app?m=${P}`);
        await page.locator("main section.panel").first().waitFor();
        await docShot(page, "web-matrix-pastel-pink-light-1366");
      }
      await ctx.close();
    }
  expect(problems).toEqual([]);
});

test("tên dài + số tiền 15 chữ số (BIG) và tên rất dài (C): số đọc được đầy đủ, không chồng, không tràn ở mọi độ rộng", async ({ page }) => {
  test.setTimeout(120_000);
  await login(page, big);
  const problems: string[] = [];
  for (const { w, h } of WIDTHS) {
    await page.setViewportSize({ width: w, height: h });
    for (const url of ["/app", "/app/transactions?p=all", "/app/accounts", "/app/analysis"]) {
      await page.goto(url);
      await page.locator("main section.panel").first().waitFor();
      await page.waitForLoadState("networkidle");
      for (const p of await layoutIssues(page)) problems.push(`BIG ${w}px ${url}: ${p}`);
    }
  }
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto("/app");
  await expect(page.getByTestId("metric-income")).toContainText("999.999.999.999.999");
  await docShot(page, "web-15-digits-390");
  await page.setViewportSize({ width: 1440, height: 900 });
  await page.goto("/app");
  await expect(page.getByTestId("metric-income")).toContainText("999.999.999.999.999");
  await docShot(page, "web-15-digits-1440");
  // C: tên hiển thị + nguồn + danh mục rất dài
  await page.context().clearCookies();
  await login(page, c);
  for (const { w, h } of [WIDTHS[0]!, WIDTHS[3]!]) {
    await page.setViewportSize({ width: w, height: h });
    for (const url of ["/app", "/app/analysis", "/app/categories"]) {
      await page.goto(url);
      await page.locator("main section.panel").first().waitFor();
      await page.waitForLoadState("networkidle");
      for (const p of await layoutIssues(page)) problems.push(`C ${w}px ${url}: ${p}`);
    }
  }
  expect(problems).toEqual([]);
});

test("zoom 200% (1366×768 → 683×384 CSS px) và 1440 → 720: menu, nút, số vẫn dùng được, không tràn ngang", async ({ page }) => {
  await login(page, d);
  const problems: string[] = [];
  for (const vp of [
    { width: 683, height: 384 },
    { width: 720, height: 450 },
  ]) {
    await page.setViewportSize(vp);
    for (const url of [`/app?m=${P}`, `/app/analysis?m=${P}`, `/app/transactions?p=${P}`, `/app/budgets?m=${P}`]) {
      await page.goto(url);
      await page.locator("main section.panel").first().waitFor();
      await page.waitForLoadState("networkidle");
      for (const p of await layoutIssues(page)) problems.push(`zoom ${vp.width}px ${url}: ${p}`);
    }
    // Menu mở được và có đủ mục
    await page.getByRole("button", { name: "Mở menu" }).click();
    await expect(page.getByRole("navigation", { name: "Chức năng" }).getByRole("link", { name: "Ngân sách" })).toBeVisible();
    await page.keyboard.press("Escape");
  }
  await docShot(page, "web-zoom200-720", false);
  expect(problems).toEqual([]);
});

test("mạng chậm (mỗi API +1,5 s): có trạng thái đang tải, không nhảy dữ liệu sai, cuối cùng đúng số", async ({ page }) => {
  await login(page, d);
  await page.route("**/bff/api/**", async (route) => {
    await new Promise((r) => setTimeout(r, 1_500));
    await route.continue().catch(() => undefined);
  });
  await page.goto(`/app?m=${P}`);
  await expect(page.locator("[aria-busy='true'], [role=status]").first()).toBeVisible();
  await expect(page.getByTestId("metric-income")).toContainText("18.500.000", { timeout: 20_000 });
  await page.getByTestId("metric-expense").click();
  await expect(page.getByTestId("list-count")).toHaveText("9 giao dịch", { timeout: 20_000 });
  expect(await layoutIssues(page)).toEqual([]);
});

test("chỉ bàn phím: Tab tới menu → Phân tích, Tab tới cột biểu đồ → Enter mở danh sách, Quay lại bằng bàn phím; focus luôn thấy được", async ({ page }) => {
  await page.setViewportSize({ width: 1366, height: 768 });
  await login(page, d);
  await page.goto(`/app?m=${P}`);
  await page.locator("main section.panel").first().waitFor();
  // Tab tới mục "Phân tích" của menu
  let found = false;
  for (let i = 0; i < 40 && !found; i++) {
    await page.keyboard.press("Tab");
    found = await page.evaluate(() => document.activeElement?.textContent?.trim() === "Phân tích");
  }
  expect(found).toBe(true);
  const ring = await page.evaluate(() => {
    const st = getComputedStyle(document.activeElement!);
    return st.outlineStyle !== "none" && parseFloat(st.outlineWidth) >= 2;
  });
  expect(ring, "focus thấy được").toBe(true);
  await page.keyboard.press("Enter");
  await expect(page).toHaveURL(/\/app\/analysis/);
  await page.locator("main section.panel").first().waitFor();
  // Tab tới lát "Ăn uống" (hoặc nhãn của nó) rồi Enter
  const target = `slice-${D.categories.find((x) => x.name === "Ăn uống")!.id}`;
  found = false;
  for (let i = 0; i < 80 && !found; i++) {
    await page.keyboard.press("Tab");
    found = await page.evaluate((id) => document.activeElement?.getAttribute("data-testid") === id, target);
  }
  expect(found).toBe(true);
  await page.keyboard.press("Enter");
  await expect(page.getByTestId("list-count")).toHaveText("3 giao dịch");
  await page.getByTestId("list-back").focus();
  await page.keyboard.press("Enter");
  await expect(page).toHaveURL(/\/app\/analysis/);
});

// ------------------------------------------------------------------ Ảnh chụp bàn giao

test("ảnh: dashboard A và quản trị xem A (1440 / 390); thu chi người dùng; lịch sử truy cập; chi tiết có ảnh", async ({ page, browser }) => {
  test.setTimeout(120_000);
  for (const { w, h } of [WIDTHS[4]!, WIDTHS[0]!]) {
    await page.setViewportSize({ width: w, height: h });
    await login(page, a);
    await page.goto("/app");
    await page.locator("main section.panel").first().waitFor();
    await page.waitForLoadState("networkidle");
    await docShot(page, `web-dashboard-A-${w}`);
    await page.goto("/app/history");
    await expect(page.getByTestId("access-history")).toBeVisible();
    await page.waitForLoadState("networkidle");
    await docShot(page, `web-access-history-${w}`);
    await page.context().clearCookies();

    const ctx = await browser.newContext({ viewport: { width: w, height: h }, locale: "vi-VN", timezoneId: "Asia/Ho_Chi_Minh" });
    const adm = await ctx.newPage();
    await login(adm, viewer);
    await adm.goto("/admin/finance");
    await adm.getByLabel("Tìm người dùng").fill(state.run);
    await expect(adm.getByTestId("owner-list").locator("a").first()).toBeVisible();
    await docShot(adm, `web-admin-pick-user-${w}`);
    await openAccess(adm, a.id);
    await adm.getByRole("tab", { name: "Tổng quan" }).click();
    await adm.locator("[role=tabpanel] section.panel").first().waitFor();
    await adm.waitForLoadState("networkidle");
    await docShot(adm, `web-admin-view-A-${w}`);
    expect(await layoutIssues(adm)).toEqual([]);
    await ctx.close();
  }
  // Chi tiết giao dịch có ảnh thật (A, cá nhân)
  await page.setViewportSize({ width: 1440, height: 900 });
  await login(page, a);
  await page.goto("/app/transactions?p=all");
  await page.getByTestId("txn-row").filter({ hasText: "Ăn trưa A" }).first().click();
  const detail = page.getByRole("dialog", { name: "Chi tiết giao dịch" });
  await expect(detail.locator("img").first()).toBeVisible();
  await docShot(page, "web-detail-images-1440", false);
  await shot(page, "v4-d-detail-images");
});

test("@mobile quản trị trên điện thoại: banner người đang xem + Thoát, tab cuộn ngang, đổi người không lẫn dữ liệu", async ({ page }) => {
  await login(page, viewer);
  await openAccess(page, a.id);
  await expect(page.getByTestId("admin-banner")).toContainText(`Đang xem ${a.displayName}`);
  await expect(page.getByTestId("admin-exit")).toBeVisible();
  expect(await layoutIssues(page)).toEqual([]);
  await page.getByRole("tab", { name: "Tổng quan" }).click();
  await page.locator("[role=tabpanel] section.panel").first().waitFor();
  expect(await layoutIssues(page)).toEqual([]);
  await docShot(page, "web-admin-view-A-mobile");
  await page.getByTestId("admin-exit").click();
  await expect(page).toHaveURL(/\/admin\/finance$/);
  await openAccess(page, b.id);
  await expect(page.getByText("Bí mật của B").first()).toBeVisible();
  await expect(page.locator("main")).not.toContainText("Ăn trưa A");
});
