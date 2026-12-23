import { afterEach, describe, expect, it, vi } from "vitest";
import { classifyStatus, fallbackError, parseRetryAfter, retryDelayMs } from "@/lib/http-errors";
import { BffError, errorFromResponse, request, shouldRetryQuery } from "@/lib/bff";
import { callUpstream } from "@/server/lintin/upstream";

const NOW = Date.parse("2026-12-23T10:00:00Z");

describe("parseRetryAfter", () => {
  it("delta-seconds", () => {
    expect(parseRetryAfter("56", NOW)).toBe(56);
    expect(parseRetryAfter(" 2 ", NOW)).toBe(2);
    expect(parseRetryAfter("0", NOW)).toBeUndefined();
    expect(parseRetryAfter("-3", NOW)).toBeUndefined();
    expect(parseRetryAfter("1.5", NOW)).toBeUndefined();
    expect(parseRetryAfter("", NOW)).toBeUndefined();
    expect(parseRetryAfter(null, NOW)).toBeUndefined();
    expect(parseRetryAfter("abc", NOW)).toBeUndefined();
  });
  it("HTTP-date", () => {
    expect(parseRetryAfter("Wed, 23 Dec 2026 10:01:30 GMT", NOW)).toBe(90);
    expect(parseRetryAfter("Wed, 23 Dec 2026 10:00:00 GMT", NOW)).toBeUndefined(); // đã qua
    expect(parseRetryAfter("Wed, 23 Dec 2026 09:00:00 GMT", NOW)).toBeUndefined();
  });
});

describe("classifyStatus", () => {
  it("permanent / temporary / other", () => {
    for (const s of [413, 415, 422, 403, 404]) expect(classifyStatus(s)).toBe("permanent");
    for (const s of [429, 502, 503, 504, 0]) expect(classifyStatus(s)).toBe("temporary");
    for (const s of [400, 401, 409, 500]) expect(classifyStatus(s)).toBe("other");
    expect(new BffError(503, "BUSY", "x").kind).toBe("temporary");
  });
});

describe("errorFromResponse", () => {
  it("HTML 413 của proxy → PAYLOAD_TOO_LARGE, permanent", () => {
    const e = errorFromResponse(413, null, null, true);
    expect(e).toMatchObject({ status: 413, code: "PAYLOAD_TOO_LARGE", message: "Dữ liệu gửi lên quá lớn", retryAfter: undefined });
    expect(e.kind).toBe("permanent");
  });
  it("HTML 502 → UPSTREAM_UNAVAILABLE, temporary; thao tác ghi báo chưa rõ đã lưu", () => {
    const r = errorFromResponse(502, null, null, false);
    expect(r).toMatchObject({ code: "UPSTREAM_UNAVAILABLE", kind: "temporary" });
    expect(errorFromResponse(502, null, null, true).message).toContain("chưa rõ đã lưu");
  });
  it("HTML 429 / 503 kèm Retry-After (số giây và HTTP-date)", () => {
    expect(errorFromResponse(429, "30", null)).toMatchObject({ code: "RATE_LIMITED", retryAfter: 30 });
    const at = new Date(Date.now() + 120_000).toUTCString();
    const e = errorFromResponse(503, at, null);
    expect(e.code).toBe("BUSY");
    expect(e.retryAfter).toBeGreaterThanOrEqual(119);
    expect(e.retryAfter).toBeLessThanOrEqual(121);
  });
  it("ApiResponse giữ nguyên mã / câu báo / details; retryAfterSeconds dự phòng khi thiếu header", () => {
    const body = { success: false, data: null, error: { code: "RATE_LIMITED", message: "Gửi quá nhanh", details: { limit: 5, unit: "minute", retryAfterSeconds: 56 } } };
    expect(errorFromResponse(429, null, body)).toMatchObject({ code: "RATE_LIMITED", message: "Gửi quá nhanh", retryAfter: 56 });
    expect(errorFromResponse(429, "7", body).retryAfter).toBe(7);
    const v = errorFromResponse(422, null, { success: false, data: null, error: { code: "CONTENT_TOO_LONG", message: "Quá dài", details: { Q: "Từ khoá tối đa 200 ký tự", limit: 200 } } });
    expect(v.fieldErrors).toEqual({ q: "Từ khoá tối đa 200 ký tự" });
  });
  it("JSON không phải phong bì / 200 không hợp lệ", () => {
    expect(errorFromResponse(500, null, { foo: 1 })).toMatchObject({ code: "HTTP_500" });
    expect(errorFromResponse(200, null, null)).toMatchObject({ code: "BAD_RESPONSE" });
  });
});

describe("request() với phản hồi HTML", () => {
  afterEach(() => vi.unstubAllGlobals());
  it("HTML 413 / 502 → BffError ổn định", async () => {
    for (const [status, code] of [
      [413, "PAYLOAD_TOO_LARGE"],
      [502, "UPSTREAM_UNAVAILABLE"],
      [503, "BUSY"],
    ] as const) {
      vi.stubGlobal("fetch", async () => new Response("<html><body>nginx</body></html>", { status, headers: { "content-type": "text/html", "retry-after": "5" } }));
      const err = await request("http://x/bff/api/me", { method: "POST", body: { a: 1 } }).catch((e: unknown) => e);
      expect(err).toBeInstanceOf(BffError);
      expect(err).toMatchObject({ status, code, retryAfter: 5 });
    }
  });
  it("mất mạng → OFFLINE, temporary", async () => {
    vi.stubGlobal("fetch", async () => {
      throw new TypeError("Failed to fetch");
    });
    const err = (await request("http://x/bff/api/me").catch((e: unknown) => e)) as BffError;
    expect(err.code).toBe("OFFLINE");
    expect(err.kind).toBe("temporary");
  });
});

describe("BFF callUpstream với HTML của proxy", () => {
  const call = (status: number, body: string, headers: Record<string, string> = {}, method = "POST") =>
    callUpstream("http://api/api/v1", { method, path: "/me/x" }, { timeoutMs: 1000, fetchImpl: async () => new Response(body || null, { status, headers }) });
  it("HTML 413 / 502 / 503 → phong bì có mã ổn định, giữ Retry-After", async () => {
    const a = await call(413, "<html>413 Request Entity Too Large</html>", { "content-type": "text/html" });
    expect(a).toMatchObject({ status: 413, body: { success: false, error: { code: "PAYLOAD_TOO_LARGE" } } });
    const b = await call(502, "<html>Bad Gateway</html>");
    expect(b.body?.error?.code).toBe("UPSTREAM_UNAVAILABLE");
    expect(b.body?.error?.message).toContain("chưa rõ đã lưu");
    const c = await call(503, "", { "retry-after": "Wed, 23 Dec 2026 10:01:30 GMT" }, "GET");
    expect(c).toMatchObject({ status: 503, retryAfter: "Wed, 23 Dec 2026 10:01:30 GMT", body: { error: { code: "BUSY" } } });
    const d = await call(429, "<html>Too Many</html>", { "retry-after": "12" });
    expect(d).toMatchObject({ retryAfter: "12", body: { error: { code: "RATE_LIMITED" } } });
  });
  it("ApiResponse JSON đi qua nguyên vẹn", async () => {
    const env = { success: false, data: null, error: { code: "CONTENT_TOO_LONG", message: "Quá dài", details: { q: "x" } } };
    const r = await call(422, JSON.stringify(env), { "content-type": "application/json" });
    expect(r.body).toEqual(env);
  });
});

describe("thử lại truy vấn đọc", () => {
  it("chỉ lỗi tạm thời / 5xx; dừng khi Retry-After quá dài", () => {
    expect(shouldRetryQuery(new BffError(503, "BUSY", "x"))).toBe(true);
    expect(shouldRetryQuery(new BffError(0, "OFFLINE", "x"))).toBe(true);
    expect(shouldRetryQuery(new BffError(500, "HTTP_500", "x"))).toBe(true);
    expect(shouldRetryQuery(new BffError(429, "RATE_LIMITED", "x", undefined, 5))).toBe(true);
    expect(shouldRetryQuery(new BffError(429, "RATE_LIMITED", "x", undefined, 60))).toBe(false);
    for (const s of [400, 401, 403, 404, 409, 413, 422]) expect(shouldRetryQuery(new BffError(s, "X", "x"))).toBe(false);
  });
  it("luỹ thừa 2 + jitter, có trần, không sớm hơn Retry-After", () => {
    expect(retryDelayMs(0, undefined, () => 0)).toBe(500);
    expect(retryDelayMs(0, undefined, () => 1)).toBe(1000);
    expect(retryDelayMs(3, undefined, () => 1)).toBe(8000);
    expect(retryDelayMs(20, undefined, () => 1)).toBe(30_000);
    expect(retryDelayMs(0, 5, () => 0)).toBe(5000);
    expect(retryDelayMs(0, 5, () => 1)).toBe(5250);
  });
  it("fallbackError có câu báo tiếng Việt cho mọi mã", () => {
    for (const s of [413, 415, 429, 502, 503, 504]) expect(fallbackError(s).message).toMatch(/[ạ-ỹ]|á|à|ả/);
  });
});
