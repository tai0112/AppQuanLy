import { describe, expect, it, vi } from "vitest";
import { SessionStore } from "@/server/session/store";
import { Gateway } from "@/server/lintin/gateway";
import type { AuthPayload } from "@/server/lintin/types";

const auth = (n: number, user = "a"): AuthPayload =>
  ({
    accessToken: `acc${n}`,
    refreshToken: `ref${n}`,
    accessTokenExpiresAt: new Date(Date.now() + 15 * 60_000).toISOString(),
    user: { id: `id-${user}`, username: user, displayName: user.toUpperCase() },
  }) as unknown as AuthPayload;

const json = (status: number, body: unknown, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", ...headers } });

/** API giả: token hợp lệ = accN mới nhất; /auth/refresh đổi refN → N+1 sau một nhịp. */
function fakeApi(opts: { refreshFails?: boolean; refreshDelay?: number } = {}) {
  let current = 1;
  const calls = { refresh: 0, logout: [] as string[], data: [] as string[] };
  const fetchImpl = vi.fn(async (url: string, init: RequestInit) => {
    const path = new URL(url).pathname.replace("/api/v1", "");
    const authz = (init.headers as Record<string, string>).Authorization;
    if (path === "/auth/refresh") {
      calls.refresh++;
      await new Promise((r) => setTimeout(r, opts.refreshDelay ?? 5));
      if (opts.refreshFails) return json(401, { success: false, error: { code: "INVALID", message: "x" } });
      const body = JSON.parse(String(init.body)) as { refreshToken: string };
      if (body.refreshToken !== `ref${current}`) return json(401, { success: false });
      current++;
      return json(200, { success: true, data: auth(current) });
    }
    if (path === "/auth/logout") {
      calls.logout.push(JSON.parse(String(init.body)).refreshToken);
      return json(200, { success: true, data: null });
    }
    calls.data.push(authz ?? "");
    if (authz !== `Bearer acc${current}`) return json(401, {}, { "www-authenticate": 'Bearer error="invalid_token"' });
    return json(200, { success: true, data: { path } });
  });
  return { fetchImpl, calls };
}

function setup(o?: Parameters<typeof fakeApi>[0]) {
  const api = fakeApi(o);
  const store = new SessionStore({ max: 100, idleMs: 60 * 60_000 });
  const gw = new Gateway(store, { base: () => "http://api.test/api/v1", timeoutMs: () => 2000, fetchImpl: api.fetchImpl });
  return { api, store, gw };
}

describe("làm mới token", () => {
  it("token còn hợp lệ → không refresh", async () => {
    const { api, store, gw } = setup();
    const s = store.create(auth(1));
    const results = await Promise.all(Array.from({ length: 10 }, () => gw.call(s, { method: "GET", path: "/me" })));
    expect(results.every((r) => "status" in r && r.status === 200)).toBe(true);
    expect(api.calls.refresh).toBe(0);
  });

  it("10 yêu cầu đồng thời gặp 401 Bearer → chỉ refresh MỘT lần, tất cả thành công", async () => {
    const api = fakeApi();
    const store = new SessionStore({ max: 100, idleMs: 3_600_000 });
    const gw = new Gateway(store, { base: () => "http://api.test/api/v1", timeoutMs: () => 2000, fetchImpl: api.fetchImpl });
    // Phiên giữ acc0/ref1: acc0 bị từ chối, ref1 đổi được
    const s = store.create({ ...auth(1), accessToken: "acc0" } as AuthPayload);
    const results = await Promise.all(Array.from({ length: 10 }, () => gw.call(s, { method: "GET", path: "/me" })));
    expect(results.every((r) => "status" in r && r.status === 200)).toBe(true);
    expect(api.calls.refresh).toBe(1);
    expect(s.access).toBe("acc2");
    expect(s.refresh).toBe("ref2");
    expect(s.gen).toBe(2);
  });

  it("refresh bị từ chối → huỷ phiên, mọi yêu cầu nhận expired, không lặp vô hạn", async () => {
    const { api, store, gw } = setup({ refreshFails: true });
    const s = store.create({ ...auth(1), accessToken: "acc0" } as AuthPayload);
    const results = await Promise.all(Array.from({ length: 5 }, () => gw.call(s, { method: "GET", path: "/me" })));
    expect(results.every((r) => "expired" in r)).toBe(true);
    expect(api.calls.refresh).toBe(1);
    expect(store.get(s.id)).toBeUndefined();
  });

  it("đăng xuất trong lúc refresh → phiên không sống lại, refresh token mới bị thu hồi", async () => {
    const { api, store, gw } = setup({ refreshDelay: 30 });
    const s = store.create({ ...auth(1), accessToken: "acc0" } as AuthPayload);
    const pending = gw.call(s, { method: "GET", path: "/me" });
    await new Promise((r) => setTimeout(r, 5));
    await gw.logout(s);
    const r = await pending;
    expect("expired" in r).toBe(true);
    expect(store.get(s.id)).toBeUndefined();
    expect(api.calls.logout).toContain("ref2"); // token mới sinh ra trong lúc refresh đã bị thu hồi
  });

  it("401 không có WWW-Authenticate Bearer → không refresh, không gửi lại", async () => {
    const fetchImpl = vi.fn(async () => json(401, { success: false }));
    const store = new SessionStore({ max: 10, idleMs: 3_600_000 });
    const gw = new Gateway(store, { base: () => "http://api.test/api/v1", timeoutMs: () => 2000, fetchImpl });
    const s = store.create(auth(1));
    const r = await gw.call(s, { method: "PATCH", path: "/me/transactions/x", body: {} });
    expect("status" in r && r.status).toBe(401);
    expect(fetchImpl).toHaveBeenCalledTimes(1);
  });

  it("403 xoá cache quyền của phiên", async () => {
    const fetchImpl = vi.fn(async () => json(403, { success: false }));
    const store = new SessionStore({ max: 10, idleMs: 3_600_000 });
    const gw = new Gateway(store, { base: () => "http://api.test/api/v1", timeoutMs: () => 2000, fetchImpl });
    const s = store.create(auth(1));
    s.perms = { value: { codes: ["X"] } as never, at: Date.now() };
    await gw.call(s, { method: "GET", path: "/admin/roles" });
    expect(s.perms).toBeUndefined();
  });
});

describe("kho phiên", () => {
  it("hai người dùng có phiên riêng, ID ngẫu nhiên, CSRF riêng", () => {
    const store = new SessionStore({ max: 10, idleMs: 1000 });
    const a = store.create(auth(1, "a"));
    const b = store.create(auth(1, "b"));
    expect(a.id).not.toBe(b.id);
    expect(a.csrf).not.toBe(b.csrf);
    expect(store.get(a.id)?.userId).toBe("id-a");
    expect(store.get(b.id)?.userId).toBe("id-b");
    expect(store.get("khong-ton-tai")).toBeUndefined();
  });
  it("hết hạn khi không dùng và giới hạn số phiên", () => {
    let t = 0;
    const store = new SessionStore({ max: 2, idleMs: 1000, now: () => t });
    const a = store.create(auth(1, "a"));
    t = 10;
    store.create(auth(1, "b"));
    t = 20;
    store.create(auth(1, "c")); // đầy → bỏ phiên ít dùng nhất (a)
    expect(store.get(a.id)).toBeUndefined();
    expect(store.size).toBe(2);
    t = 5000;
    store.sweep();
    expect(store.size).toBe(0);
  });
});
