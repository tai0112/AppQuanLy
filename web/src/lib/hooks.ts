"use client";

import { useEffect, useState } from "react";

/** Giá trị trễ (gõ tìm kiếm): cập nhật trong callback hẹn giờ, không setState đồng bộ trong effect. */
export function useDebounced<T>(value: T, ms = 300): T {
  const [v, setV] = useState(value);
  useEffect(() => {
    const t = setTimeout(() => setV(value), ms);
    return () => clearTimeout(t);
  }, [value, ms]);
  return v;
}

/** Số trang tự về 1 khi bộ lọc (key) đổi — tính từ trạng thái, không cần effect. */
export function usePageFor(key: string): [number, (p: number) => void] {
  const [s, setS] = useState({ key, page: 1 });
  const page = s.key === key ? s.page : 1;
  return [page, (p: number) => setS({ key, page: p })];
}
