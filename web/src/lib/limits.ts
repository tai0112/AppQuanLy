/**
 * Giới hạn công khai dùng chung với backend và app (bản sao của docs/security/public-limits.json; backend cũng trả
 * cùng hình dạng ở GET /api/v1/limits). Test `tests/unit/limits.test.ts` so khớp hai bản — sửa một bên phải sửa bên kia.
 */
export const PUBLIC_LIMITS = {
  version: 1,
  post: { maxChars: 5000, maxPhotos: 10, maxPhotoBytes: 31_457_280, locationMaxChars: 200 },
  comment: { maxChars: 1000 },
  message: { maxChars: 4000 },
  search: { maxChars: 200 },
  upload: { maxImageBytes: 5_242_880 },
} as const;

export type PublicLimits = typeof PUBLIC_LIMITS;

let segmenter: Intl.Segmenter | null | undefined;

/**
 * Số ký tự hiển thị = extended grapheme cluster (UAX #29), cùng quy ước với backend (`StringInfo.LengthInTextElements`)
 * và Flutter (`characters`): "ệ" NFC hay NFD, emoji ZWJ, cờ, màu da đều tính 1.
 */
export function countGraphemes(text: string): number {
  if (!text) return 0;
  if (segmenter === undefined) segmenter = typeof Intl !== "undefined" && "Segmenter" in Intl ? new Intl.Segmenter(undefined, { granularity: "grapheme" }) : null;
  if (!segmenter) return Array.from(text).length; // trình duyệt quá cũ: đếm code point (không bao giờ cắt chữ)
  return Array.from(segmenter.segment(text)).length;
}

/** Trạng thái bộ đếm "n/limit" — không cắt, không tự chia văn bản; vượt thì chặn gửi kèm câu báo. */
export function limitState(text: string, limit: number) {
  const count = countGraphemes(text);
  const over = count > limit;
  return { count, limit, over, label: `${count}/${limit}`, message: over ? `Vượt quá ${limit} ký tự (hiện ${count}). Hãy rút gọn trước khi gửi.` : null };
}
