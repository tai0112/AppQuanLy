"use client";

import { use } from "react";
import { UserDataPage } from "@/features/admin/user-data";
import { ErrorState } from "@/components/ui/states";
import { BffError } from "@/lib/bff";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export default function Page({ params }: { params: Promise<{ userId: string }> }) {
  const { userId } = use(params);
  if (!UUID.test(userId)) return <ErrorState error={new BffError(404, "NOT_FOUND", "Mã người dùng không hợp lệ")} />;
  // key = userId: đổi người dùng → dựng lại toàn bộ (đóng form, bỏ lựa chọn / phiên truy cập của người trước)
  return <UserDataPage key={userId.toLowerCase()} userId={userId.toLowerCase()} />;
}
