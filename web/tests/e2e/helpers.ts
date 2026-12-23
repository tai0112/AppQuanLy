import { expect, type APIRequestContext, type Page } from "@playwright/test";
import { readFileSync } from "node:fs";
import path from "node:path";

export interface TestUser {
  key: string;
  username: string;
  password: string;
  displayName: string;
  id: string;
}
export interface State {
  run: string;
  api: string;
  users: Record<"a" | "b" | "admin" | "viewer" | "editor" | "usermgr" | "creator" | "c" | "h" | "d" | "fx" | "p" | "planadmin" | "np" | "bj" | "big", TestUser>;
  finA: { accountId: string; catIn: string; catOut: string; txIds: string[]; archivedAccountId: string; outsideAccountId: string; imageIds: string[] };
  finC: { accountId: string; categories: string[]; amounts: number[] };
  finH: { count: number; income: string; expense: string; oldestNote: string; firstAt: string };
  finB: { accountId: string; catIn: string; catOut: string; txIds: string[] };
  /** D: dữ liệu tương đương mẫu V4 (tháng mốc tương đối so với hôm nay). */
  finD: {
    periodKey: string;
    accounts: { id: string; name: string }[];
    categories: { id: string; name: string }[];
    income: string;
    expense: string;
    net: string;
    /** Định mức tháng: Ăn uống 2.000.000 (vượt), Mua sắm 3.000.000. */
    budgets: { food: string; shop: string };
  };
  /** P: hũ "Quỹ dự phòng" mục tiêu 10.000.000, đã nạp 1.000.000 từ "Ví P". */
  finP: { accountId: string; jarId: string };
  /** Đợt D: định mức FX (thiếu tỷ giá), định mức + hũ của BJ (chỉ quyền Kế hoạch). */
  finX: { fxBudgetId: string; bjBudgetId: string; bjJarId: string };
}

export const state: State = JSON.parse(readFileSync(path.join(__dirname, ".state.json"), "utf8"));
export const adminWrite = process.env.E2E_ADMIN_WRITE === "1";
export const base = process.env.E2E_BASE_URL ?? "http://localhost:3100";

export async function login(page: Page, u: TestUser, next?: string) {
  await page.goto("/login" + (next ? `?next=${encodeURIComponent(next)}` : ""));
  await page.getByLabel("Email hoặc tên đăng nhập").fill(u.username);
  await page.getByLabel("Mật khẩu", { exact: true }).fill(u.password);
  await page.getByRole("button", { name: "Đăng nhập" }).click();
  await page.waitForURL((url) => !url.pathname.startsWith("/login"));
}

/** Gọi BFF trực tiếp (không qua UI) bằng cookie của context. */
export class Bff {
  private csrf = "";
  constructor(private readonly req: APIRequestContext) {}
  static async login(req: APIRequestContext, u: TestUser) {
    const r = await req.post("/bff/auth/login", { data: { login: u.username, password: u.password }, headers: { Origin: base } });
    expect(r.status(), await r.text()).toBe(200);
    const b = new Bff(req);
    await b.refreshCsrf();
    return b;
  }
  async refreshCsrf() {
    const s = await this.req.get("/bff/session");
    if (s.ok()) this.csrf = (await s.json()).data.csrf;
  }
  async call(method: string, p: string, opts: { body?: unknown; accessId?: string; csrf?: string | null; origin?: string | null } = {}) {
    const headers: Record<string, string> = {};
    if (opts.origin !== null) headers.Origin = opts.origin ?? base;
    if (method !== "GET" && opts.csrf !== null) headers["X-CSRF-Token"] = opts.csrf ?? this.csrf;
    if (opts.accessId) headers["X-Data-Access-Id"] = opts.accessId;
    const r = await this.req.fetch("/bff/api" + p, { method, headers, data: opts.body });
    const text = await r.text();
    let json: { success?: boolean; data?: unknown; error?: { code: string; message: string; details?: unknown } } | null = null;
    try {
      json = JSON.parse(text);
    } catch {
      json = null;
    }
    return { status: r.status(), json, data: json?.data as never };
  }
}

export const reason = "Người dùng nhờ kiểm tra số liệu (E2E)";

/** Mở phiên truy cập trên trang dữ liệu người dùng (chế độ ghi nếu write). */
export async function openAccess(page: Page, ownerId: string, write = false) {
  await page.goto(`/admin/users/${ownerId}/data`);
  await page.getByLabel("Mục đích truy cập").fill(reason);
  if (write) await page.getByText("Xem và ghi thu / chi đơn giản").click();
  await page.getByRole("button", { name: "Mở phiên" }).click();
  await expect(page.getByRole("tab", { name: "Lịch sử thu chi" })).toHaveAttribute("aria-selected", "true");
}

export const shot = (page: Page, name: string) => page.screenshot({ path: `test-results/screenshots/${name}.png`, fullPage: true, animations: "disabled" });
