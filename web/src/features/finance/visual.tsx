"use client";

import type { CSSProperties, ReactNode } from "react";
import { Icon, type V4IconName } from "@/components/shell/icons";
import { formatMoney, type CurrencyInfo } from "@/lib/format";

/** Bảng màu nhóm của mẫu V4 (dùng khi danh mục chưa có màu riêng). */
export const SERIES = ["var(--bar)", "#fb9376", "#42bfa5", "#f2bd56", "#709dec", "#179974", "#379bc5", "#c98ad9"];

export const MASK = "••••••";
export const MASK_SHORT = "••";

/** Icon danh mục / nguồn tiền của app (tên Material Icons) → bộ icon nét V4. */
const MATERIAL: Record<string, V4IconName> = {
  restaurant: "food",
  local_cafe: "coffee",
  coffee: "coffee",
  fastfood: "food",
  local_dining: "food",
  local_grocery_store: "bag",
  shopping_cart: "bag",
  shopping_bag: "bag",
  checkroom: "bag",
  build: "bag",
  sell: "bag",
  home: "house",
  house: "house",
  bolt: "house",
  water_drop: "house",
  wifi: "house",
  two_wheeler: "car",
  directions_car: "car",
  local_gas_station: "car",
  flight: "car",
  local_taxi: "car",
  movie: "coffee",
  card_giftcard: "bag",
  favorite: "coffee",
  local_hospital: "target",
  medication: "target",
  fitness_center: "target",
  school: "cat",
  payments: "card",
  redeem: "card",
  credit_card: "card",
  trending_up: "wallet",
  account_balance_wallet: "card",
  savings: "save",
  account_balance: "bank",
  more_horiz: "cat",
};

export function categoryIcon(icon: string | null | undefined, type?: number): V4IconName {
  return (icon && MATERIAL[icon]) || (type === 2 ? "wallet" : "cat");
}

const ACCOUNT_TYPE_ICON: Record<number, V4IconName> = { 1: "wallet", 2: "bank", 3: "card", 4: "card" };
export const ACCOUNT_TYPE_LABEL: Record<number, string> = { 1: "Ví tiền mặt", 2: "Ngân hàng", 3: "Ví điện tử", 4: "Thẻ tín dụng", 99: "Khác" };

export function accountIcon(type: number, icon?: string | null): V4IconName {
  return (icon && MATERIAL[icon]) || ACCOUNT_TYPE_ICON[type] || "wallet";
}

/** Ô icon tròn góc theo màu (badge của mẫu). */
export function IconBadge({ icon, color = "var(--brand-600)", small }: { icon: V4IconName; color?: string; small?: boolean }) {
  return (
    <span className="badge-icon" style={{ color, ...(small ? { width: 32, height: 32, borderRadius: 11 } : {}) }} aria-hidden>
      <Icon name={icon} />
    </span>
  );
}

/**
 * Số tiền dài (vd. 15 chữ số) xuống dòng ĐÚNG chỗ tách nhóm nghìn thay vì tràn ô / bị cắt giữa chữ số:
 * chèn điểm ngắt mềm (<wbr>) sau mỗi dấu chấm / phẩy. Không đổi chữ khi sao chép.
 */
export function Breakable({ text }: { text: string }) {
  const parts = text.split(/(?<=[.,])/);
  return (
    <>
      {parts.map((p, i) => (
        <span key={i}>
          {p}
          {i < parts.length - 1 && <wbr />}
        </span>
      ))}
    </>
  );
}

/**
 * Số lớn của thẻ tổng quan: từng chữ số trượt vào khi hiện lần đầu; đổi số thì chỉ chữ số thay đổi chạy lại (khoá theo vị trí từ phải + ký tự).
 * Chỉ dùng CSS transform; chữ trong DOM luôn là số thật (trình đọc màn hình, sao chép, kiểm thử không gặp số trung gian).
 * Vẫn xuống dòng đúng chỗ tách nhóm nghìn như {@link Breakable}.
 */
export function RollingNumber({ text }: { text: string }) {
  const parts = text.split(/(?<=[.,])/);
  const total = text.length;
  const starts = parts.map((_, i) => parts.slice(0, i).reduce((n, p) => n + p.length, 0));
  return (
    <>
      {parts.map((p, i) => (
        <span key={parts.length - i}>
          <span className="whitespace-nowrap">
            {[...p].map((ch, j) => {
              const at = starts[i]! + j;
              return /\s/.test(ch) ? (
                ch
              ) : (
                <span key={`${total - at}${ch}`} className="roll" style={{ "--i": at } as CSSProperties}>
                  {ch}
                </span>
              );
            })}
          </span>
          {i < parts.length - 1 && <wbr />}
        </span>
      ))}
    </>
  );
}

/** Số tiền đầy đủ (che khi đang ẩn số). */
export const money = (v: string | null | undefined, cur: CurrencyInfo, hidden: boolean, opts?: { sign?: boolean }) => (hidden ? MASK : formatMoney(v, cur, opts));

export const pctText = (v: number, hidden = false) => (hidden ? MASK_SHORT : `${v.toLocaleString("vi-VN", { maximumFractionDigits: 1 })}%`);

/** Đơn vị rút gọn của biểu đồ theo độ lớn: tỷ / triệu / nghìn. Luôn kèm tên đơn vị ở tiêu đề biểu đồ. */
export function chartUnit(max: number, cur: CurrencyInfo): { div: number; name: string; short: string } {
  const unitName = cur.code === "VND" ? "đồng" : cur.code;
  if (max >= 1e9) return { div: 1e9, name: `Tỷ ${unitName}`, short: "tỷ" };
  if (max >= 1e6) return { div: 1e6, name: `Triệu ${unitName}`, short: "tr" };
  if (max >= 1e4) return { div: 1e3, name: `Nghìn ${unitName}`, short: "k" };
  return { div: 1, name: cur.code === "VND" ? "Đồng" : cur.code, short: "" };
}

export const unitNum = (v: number, div: number) => Number((v / div).toFixed(2)).toLocaleString("vi-VN");

/** Khung panel V4: tiêu đề, dòng phụ, hành động bên phải. */
export function Panel({ title, sub, action, children, className = "", id, labelledBy }: { title?: ReactNode; sub?: ReactNode; action?: ReactNode; children: ReactNode; className?: string; id?: string; labelledBy?: string }) {
  return (
    <section className={`panel anim-in ${className}`} id={id} aria-labelledby={labelledBy}>
      {(title || action) && (
        <div className="v4-panel-head">
          {title && <h2 id={labelledBy}>{title}</h2>}
          {action}
        </div>
      )}
      {sub && <div className="v4-hint">{sub}</div>}
      {children}
    </section>
  );
}

export function LinkButton({ children, onClick, testId }: { children: ReactNode; onClick: () => void; testId?: string }) {
  return (
    <button type="button" className="v4-link" onClick={onClick} data-testid={testId}>
      {children}
      <Icon name="arrow" size={15} />
    </button>
  );
}
