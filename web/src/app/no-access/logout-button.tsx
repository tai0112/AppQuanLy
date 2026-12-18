"use client";

import { Button } from "@/components/ui/button";

export function LogoutButton() {
  return (
    <Button
      onClick={async () => {
        await fetch("/bff/auth/logout", { method: "POST" }).catch(() => undefined);
        // Tải lại toàn trang có chủ đích: xoá mọi bộ nhớ đệm phía client của tài khoản hiện tại
        // eslint-disable-next-line @next/next/no-location-assign-relative-destination
        window.location.assign("/login");
      }}
    >
      Đăng xuất
    </Button>
  );
}
