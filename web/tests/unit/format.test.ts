import { describe, expect, it } from "vitest";
import { currencyInfo, formatMoney, parseMoneyInput } from "@/lib/format";
import { currentPeriodKey, isPeriodKey, periodOf, shiftKey } from "@/lib/period";

const VND = currencyInfo("VND");
const USD = currencyInfo("USD");

describe("tiền", () => {
  it("định dạng vi-VN từ chuỗi, giữ chính xác số lớn", () => {
    expect(formatMoney("1234567", VND)).toBe("1.234.567 ₫");
    expect(formatMoney("-20000", VND)).toBe("−20.000 ₫");
    expect(formatMoney("999999999999999", VND)).toBe("999.999.999.999.999 ₫");
    expect(formatMoney("12.5", USD)).toBe("$12,50");
    expect(formatMoney("0.0001", VND)).toBe("0,0001 ₫");
    expect(formatMoney(null, VND)).toBe("—");
    expect(formatMoney("100", VND, { sign: true })).toBe("+100 ₫");
  });
  it("đọc số nhập", () => {
    expect(parseMoneyInput("120.000", 0)).toBe("120000");
    expect(parseMoneyInput("120,000", 0)).toBe("120000");
    expect(parseMoneyInput("12,5", 2)).toBe("12.5");
    expect(parseMoneyInput("1.234,56", 2)).toBe("1234.56");
    expect(parseMoneyInput("abc", 0)).toBeNull();
    expect(parseMoneyInput("", 0)).toBeNull();
    expect(parseMoneyInput("1234567890123456", 0)).toBeNull();
  });
});

describe("kỳ tháng", () => {
  it("ngày bắt đầu 1", () => {
    const p = periodOf("2026-12", 1);
    expect(p.from).toEqual(new Date(2026, 11, 1));
    expect(p.toExclusive).toEqual(new Date(2027, 0, 1));
  });
  it("ngày bắt đầu 25 và kỳ hiện tại", () => {
    const p = periodOf("2026-12", 25);
    expect(p.from).toEqual(new Date(2026, 11, 25));
    expect(p.toExclusive).toEqual(new Date(2027, 0, 25));
    expect(currentPeriodKey(25, new Date(2027, 0, 10))).toBe("2026-12");
    expect(currentPeriodKey(25, new Date(2027, 0, 25))).toBe("2027-01");
    expect(currentPeriodKey(1, new Date(2026, 0, 1))).toBe("2026-01");
  });
  it("dịch kỳ và kiểm tra key", () => {
    expect(shiftKey("2026-12", 1)).toBe("2027-01");
    expect(shiftKey("2026-01", -1)).toBe("2025-12");
    expect(isPeriodKey("2026-13")).toBe(false);
    expect(isPeriodKey("2026-07")).toBe(true);
  });
});
