import { describe, expect, it } from "vitest";
import { computeCustomHexVars, DEFAULT_THEME, PALETTES, parseThemeCookie, serializeThemeCookie } from "@/lib/theme";

describe("theme cookie & helpers", () => {
  it("defaults to Tím Iris + Sáng (V4)", () => {
    expect(DEFAULT_THEME).toEqual({ palette: "iris", mode: "light", customHex: null });
    expect(parseThemeCookie(undefined)).toEqual(DEFAULT_THEME);
    expect(parseThemeCookie("invalid")).toEqual(DEFAULT_THEME);
    expect(parseThemeCookie("v1|unknown|unknown")).toEqual(DEFAULT_THEME);
  });

  it("roundtrips valid palette, mode, and optional HEX", () => {
    for (const p of PALETTES) {
      const s = serializeThemeCookie({ palette: p.id, mode: "dark", customHex: null });
      expect(parseThemeCookie(s)).toEqual({ palette: p.id, mode: "dark", customHex: null });
    }
    const withHex = serializeThemeCookie({ palette: "midnight", mode: "light", customHex: "#385bc2" });
    expect(parseThemeCookie(withHex)).toEqual({ palette: "midnight", mode: "light", customHex: "#385BC2" });
  });

  it("keeps old lavender cookies working as Tím Iris, with mode and HEX", () => {
    expect(parseThemeCookie("v1|lavender|dark")).toEqual({ palette: "iris", mode: "dark", customHex: null });
    expect(parseThemeCookie("v1|lavender|system|#385bc2")).toEqual({ palette: "iris", mode: "system", customHex: "#385BC2" });
    expect(parseThemeCookie("v1|turquoise|system")).toEqual({ palette: "turquoise", mode: "system", customHex: null });
    expect(PALETTES.map((p) => p.id)).toEqual(["iris", "turquoise", "midnight", "pastel-pink", "ocean"]);
  });

  it("rejects invalid HEX values in cookie", () => {
    expect(parseThemeCookie("v1|ocean|dark|not-a-hex").customHex).toBeNull();
    expect(parseThemeCookie("v1|ocean|dark|#123").customHex).toBeNull();
  });

  it("computes accessible foreground for custom HEX without touching income/expense", () => {
    const darkHexVars = computeCustomHexVars("#172E60", "light");
    expect(darkHexVars["--brand-fg"]).toBe("#FFFFFF");
    expect(darkHexVars["--income"]).toBeUndefined();
    expect(darkHexVars["--expense"]).toBeUndefined();

    const lightHexVars = computeCustomHexVars("#FFABCF", "dark");
    expect(lightHexVars["--brand-fg"]).toBe("#0B1215");
  });
});

