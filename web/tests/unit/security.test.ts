import { describe, expect, it } from "vitest";
import { clientIp, RateLimiter, safeEqual, sameOrigin } from "@/server/security";

describe("bảo mật BFF", () => {
  it("origin", () => {
    expect(sameOrigin("https://lintin.example", ["https://lintin.example"])).toBe(true);
    expect(sameOrigin("https://evil.example", ["https://lintin.example"])).toBe(false);
    expect(sameOrigin(null, ["https://lintin.example"])).toBe(false);
    expect(sameOrigin("http://localhost:3100", [], "http://localhost:3100")).toBe(true);
  });
  it("so sánh CSRF", () => {
    expect(safeEqual("abc", "abc")).toBe(true);
    expect(safeEqual("abd", "abc")).toBe(false);
    expect(safeEqual(null, "abc")).toBe(false);
    expect(safeEqual("ab", "abc")).toBe(false);
  });
  it("IP chỉ tin header proxy khi bật TRUST_PROXY", () => {
    const h = new Headers({ "x-forwarded-for": "1.1.1.1, 2.2.2.2", "cf-connecting-ip": "3.3.3.3" });
    expect(clientIp(h, false)).toBe("direct");
    expect(clientIp(h, true)).toBe("3.3.3.3");
    expect(clientIp(new Headers({ "x-forwarded-for": "9.9.9.9, 2.2.2.2" }), true)).toBe("2.2.2.2"); // phần tử cuối do NGINX thêm
  });
  it("giới hạn đăng nhập", () => {
    let t = 0;
    const rl = new RateLimiter(3, 60_000, () => t);
    expect(rl.take("ip").ok).toBe(true);
    expect(rl.take("ip").ok).toBe(true);
    expect(rl.take("ip").ok).toBe(true);
    const r = rl.take("ip");
    expect(r.ok).toBe(false);
    expect(!r.ok && r.retryAfterSec).toBe(60);
    expect(rl.take("ip-khac").ok).toBe(true);
    t = 60_001;
    expect(rl.take("ip").ok).toBe(true);
  });
});
