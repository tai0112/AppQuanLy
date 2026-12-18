import { describe, expect, it } from "vitest";
import { joinApiUrl } from "@/server/lintin/url";

describe("joinApiUrl", () => {
  const base = "http://127.0.0.1:5000/api/v1";
  it("ghép đúng một /api/v1", () => {
    expect(joinApiUrl(base, "/me/transactions")).toBe("http://127.0.0.1:5000/api/v1/me/transactions");
    expect(joinApiUrl(base + "/", "me")).toBe("http://127.0.0.1:5000/api/v1/me");
    expect(joinApiUrl("https://lintin.example/api/v1", "/me", new URLSearchParams({ q: "a b" }))).toBe("https://lintin.example/api/v1/me?q=a+b");
  });
  it("từ chối base sai và đường dẫn lặp /api", () => {
    expect(() => joinApiUrl("http://x:5000", "/me")).toThrow();
    expect(() => joinApiUrl("http://x/api/v1/api/v1", "/me")).toThrow();
    expect(() => joinApiUrl(base, "/api/v1/me")).toThrow();
    expect(() => joinApiUrl(base, "/me/../admin")).toThrow();
    expect(() => joinApiUrl(base, "//evil.com")).toThrow();
    expect(() => joinApiUrl(base, "/me?x=1")).toThrow();
  });
});
