"use client";

import Link from "next/link";
import { useQuery } from "@tanstack/react-query";
import { PageHeader } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { Card, ErrorState, Skeleton } from "@/components/ui/states";
import { bff } from "@/lib/bff";
import { adminNav, hasAny } from "@/lib/perms";
import { NAV_ICONS, type NavIconName } from "@/components/shell/icons";

function NavIcon({ name, className }: { name: NavIconName; className?: string }) {
  const I = NAV_ICONS[name];
  return <I className={className} />;
}

interface Stats {
  totalRequests: number;
  errorRequests: number;
  avgDurationMs: number;
  todayRequests: number;
  todayErrors: number;
}

export default function AdminHome() {
  const { session, can } = useSession();
  const stats = useQuery({ queryKey: ["log-stats"], queryFn: ({ signal }) => bff<Stats>("/admin/logs/stats", { signal }), enabled: can("QUAN_TRI.NHAT_KY") });
  const links = adminNav.filter((n) => n.href !== "/admin" && hasAny(session.codes, n.codes));
  return (
    <>
      <PageHeader title="Quản trị" subtitle="Lối tắt theo công việc bạn được cấp quyền" />
      {can("QUAN_TRI.NHAT_KY") && (
        <div className="mb-5 grid grid-cols-2 gap-3 lg:grid-cols-4">
          {stats.isError ? (
            <div className="col-span-full">
              <ErrorState error={stats.error} onRetry={() => stats.refetch()} />
            </div>
          ) : (
            (
              [
                ["Yêu cầu hôm nay", stats.data?.todayRequests],
                ["Lỗi hôm nay", stats.data?.todayErrors],
                ["Tổng yêu cầu (đang lưu)", stats.data?.totalRequests],
                ["Thời gian TB (ms)", stats.data?.avgDurationMs],
              ] as [string, number | undefined][]
            ).map(([label, v]) => (
              <Card key={label}>
                <p className="text-sm text-muted">{label}</p>
                {v === undefined ? <Skeleton className="mt-2 h-7 w-20" /> : <p className="text-2xl font-semibold tabular-nums">{v.toLocaleString("vi-VN")}</p>}
              </Card>
            ))
          )}
        </div>
      )}
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3">
        {links.map((l) => (
          <Link key={l.href} href={l.href} className="surface anim-in rounded-2xl p-5 transition-transform hover:-translate-y-0.5">
            <NavIcon name={l.icon} className="size-7 text-brand-600 dark:text-brand-100" />
            <p className="mt-2 font-semibold">{l.label}</p>
          </Link>
        ))}
      </div>
    </>
  );
}
