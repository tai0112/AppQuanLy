import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import path from "node:path";
import { PUBLIC_LIMITS, countGraphemes, limitState } from "@/lib/limits";

describe("PUBLIC_LIMITS khớp docs/security/public-limits.json", () => {
  it("bằng nhau sâu", () => {
    const file = path.resolve(import.meta.dirname, "../../../docs/security/public-limits.json");
    expect(JSON.parse(readFileSync(file, "utf8"))).toEqual(PUBLIC_LIMITS);
  });
});

describe("countGraphemes", () => {
  it("đếm theo grapheme cluster", () => {
    expect("e\u0323\u0302").not.toBe("\u1EC7");
    expect(countGraphemes("\u1EC7")).toBe(1); // ệ NFC
    expect(countGraphemes("e\u0323\u0302")).toBe(1); // ệ NFD
    expect(countGraphemes("👨‍👩‍👧‍👦")).toBe(1);
    expect(countGraphemes("🇻🇳")).toBe(1);
    expect(countGraphemes("👍🏽")).toBe(1);
    expect(countGraphemes("Tiếng Việt")).toBe(10);
    expect(countGraphemes("Tiếng Việt".normalize("NFD"))).toBe(10);
    expect(countGraphemes("")).toBe(0);
  });
  it("bộ đếm n/limit: đúng trần thì được, vượt 1 thì chặn, không cắt chữ", () => {
    const at = "👨‍👩‍👧‍👦".repeat(200);
    expect(limitState(at, PUBLIC_LIMITS.search.maxChars)).toMatchObject({ count: 200, over: false, label: "200/200", message: null });
    const over = at + "e\u0323\u0302";
    const s = limitState(over, PUBLIC_LIMITS.search.maxChars);
    expect(s).toMatchObject({ count: 201, over: true, label: "201/200" });
    expect(s.message).toContain("200");
  });
});
