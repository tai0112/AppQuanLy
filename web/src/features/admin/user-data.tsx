"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { z } from "zod";
import { bff, BffError, request } from "@/lib/bff";
import { formatDateTime } from "@/lib/format";
import { useSession } from "@/components/providers";
import { Button } from "@/components/ui/button";
import { Field, Textarea } from "@/components/ui/field";
import { Badge, Card, ErrorState, LoadingBlock } from "@/components/ui/states";
import { OverviewView } from "@/features/finance/overview-view";
import { TransactionsView } from "@/features/finance/transactions-view";
import { AccountsView } from "@/features/finance/accounts-view";
import { CategoriesView } from "@/features/finance/categories-view";
import type { FinanceScope } from "@/features/finance/types";
import { AuditsList } from "./audits-list";
import type { DataAccess, DataCapabilities, DataOwner } from "./types";

type Tab = "overview" | "transactions" | "accounts" | "categories" | "audits";

/**
 * Quản lý dữ liệu của MỘT người dùng. Toàn bộ trạng thái (phiên truy cập, form, bộ lọc, cache) gắn với userId:
 * trang được dựng lại theo key=userId nên đổi người → đóng form cũ, bỏ lựa chọn, kết quả đến muộn của người trước bị bỏ.
 */
export function UserDataPage({ userId }: { userId: string }) {
  const { session, can } = useSession();
  const router = useRouter();
  const qc = useQueryClient();
  const [access, setAccess] = useState<DataAccess | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [tab, setTab] = useState<Tab>("overview");

  const owner = useQuery({ queryKey: ["data-owner", userId], queryFn: ({ signal }) => bff<DataOwner>(`/admin/data/users/${userId}`, { signal }), retry: false });
  const caps = useQuery({ queryKey: ["data-caps", session.userId], queryFn: ({ signal }) => bff<DataCapabilities>("/admin/data/capabilities", { signal }) });

  // Phiên hết hạn / bị thu hồi / mất quyền giữa chừng → quay về bước mở phiên (không giữ dữ liệu cũ trên màn hình)
  useEffect(() => {
    if (!access) return;
    const unsub = qc.getQueryCache().subscribe((ev) => {
      const err = ev.query.state.error;
      const key = ev.query.queryKey;
      if (key[0] === "admin" && key[1] === userId && err instanceof BffError && (err.code === "ACCESS_REQUIRED" || err.status === 403)) {
        qc.removeQueries({ queryKey: ["admin", userId] });
        setAccess(null);
        setNotice(err.code === "ACCESS_REQUIRED" ? "Phiên truy cập đã hết hạn hoặc bị đóng. Mở lại nếu cần." : "Quyền xem dữ liệu đã bị thu hồi.");
        void request("/bff/session?refresh=1").catch(() => undefined);
      }
    });
    const timer = setInterval(() => {
      if (Date.parse(access.expiresAt) <= Date.now()) {
        qc.removeQueries({ queryKey: ["admin", userId] });
        setAccess(null);
        setNotice("Phiên truy cập đã hết hạn. Mở lại nếu cần.");
      }
    }, 15_000);
    return () => {
      unsub();
      clearInterval(timer);
    };
  }, [access, qc, userId]);

  // Rời trang → đóng phiên truy cập (best effort) và xoá cache dữ liệu của người này
  useEffect(() => {
    return () => {
      qc.removeQueries({ queryKey: ["admin", userId] });
    };
  }, [qc, userId]);

  async function exit() {
    if (access) await bff(`/admin/data/users/${userId}/access/${access.accessId}`, { method: "DELETE" }).catch(() => undefined);
    qc.removeQueries({ queryKey: ["admin", userId] });
    setAccess(null);
    router.push("/admin/users");
  }

  if (!can("QUAN_TRI.DU_LIEU_GIAO_DICH_XEM")) return <ErrorState error={new BffError(403, "FORBIDDEN", "Bạn chưa được cấp quyền xem dữ liệu người dùng (QUAN_TRI.DU_LIEU_GIAO_DICH_XEM)")} />;
  if (owner.isPending) return <LoadingBlock rows={4} />;
  if (owner.isError) return <ErrorState error={owner.error} onRetry={() => owner.refetch()} />;
  const o = owner.data;
  const ownerLabel = `${o.displayName} (@${o.username})`;
  const scope: FinanceScope | null = access ? { kind: "admin", ownerId: userId, accessId: access.accessId, canEdit: access.canEdit && access.mode === "edit" } : null;

  return (
    <div className="flex flex-col gap-4">
      <div className="surface sticky top-14 z-10 rounded-2xl border-l-4 border-l-amber-500 p-4 shadow-sm lg:top-2" role="region" aria-label="Đối tượng đang quản lý">
        <div className="flex flex-wrap items-start justify-between gap-3">
          <div className="min-w-0">
            <p className="text-sm text-muted">Đang quản lý dữ liệu của</p>
            <p className="truncate text-lg font-semibold">
              {o.displayName} <span className="font-normal text-muted">@{o.username}</span>
            </p>
            <p className="text-xs text-muted">
              ID {o.id} · {o.emailMasked} {o.isLocked && <Badge tone="red">Đã khoá</Badge>}
            </p>
          </div>
          <div className="text-sm sm:text-right">
            <p>
              Người thao tác: <b>{session.displayName}</b> (@{session.username})
            </p>
            {access ? (
              <>
                <p>
                  Chế độ: {access.mode === "edit" ? <Badge tone="amber">Xem & sửa</Badge> : <Badge tone="blue">Chỉ xem</Badge>} · hết hạn {formatDateTime(access.expiresAt)}
                </p>
                <p className="max-w-md truncate text-muted" title={access.reason}>
                  Mục đích: {access.reason}
                </p>
              </>
            ) : (
              <p className="text-muted">Chưa mở phiên truy cập</p>
            )}
          </div>
        </div>
        <div className="mt-3 flex flex-wrap gap-2">
          <Button variant="secondary" size="sm" onClick={exit}>
            ← Thoát về danh sách
          </Button>
          <Link href="/admin/users" className="sr-only">
            Danh sách người dùng
          </Link>
        </div>
      </div>

      {notice && (
        <p role="status" className="rounded-xl bg-amber-500/10 px-3 py-2 text-sm">
          {notice}
        </p>
      )}

      {!access || !scope ? (
        <OpenAccess
          userId={userId}
          ownerLabel={ownerLabel}
          caps={caps.data}
          onOpened={(a) => {
            setNotice(null);
            setAccess(a);
          }}
        />
      ) : (
        <>
          <div role="tablist" aria-label="Dữ liệu" className="flex gap-1 overflow-x-auto rounded-xl surface-2 p-1 text-sm">
            {(
              [
                ["overview", "Tổng quan"],
                ["transactions", "Giao dịch"],
                ["accounts", "Nguồn tiền"],
                ["categories", "Danh mục"],
                ...(can("QUAN_TRI.DU_LIEU_NHAT_KY") ? [["audits", "Nhật ký truy cập"]] : []),
              ] as [Tab, string][]
            ).map(([k, label]) => (
              <button key={k} role="tab" aria-selected={tab === k} onClick={() => setTab(k)} className={`whitespace-nowrap rounded-lg px-3 py-1.5 transition-colors ${tab === k ? "surface font-medium shadow-sm" : "text-muted"}`}>
                {label}
              </button>
            ))}
          </div>
          <div role="tabpanel">
            {tab === "overview" && <OverviewView scope={scope} onOpenList={() => setTab("transactions")} />}
            {tab === "transactions" && <TransactionsView scope={scope} urlSync={false} ownerLabel={ownerLabel} />}
            {tab === "accounts" && <AccountsView scope={scope} />}
            {tab === "categories" && <CategoriesView scope={scope} />}
            {tab === "audits" && (
              <Card>
                <AuditsList ownerId={userId} />
              </Card>
            )}
          </div>
        </>
      )}
    </div>
  );
}

const openSchema = z.object({ reason: z.string().trim().min(5, "Nhập mục đích (tối thiểu 5 ký tự)").max(500), mode: z.enum(["view", "edit"]) });

function OpenAccess({ userId, ownerLabel, caps, onOpened }: { userId: string; ownerLabel: string; caps?: DataCapabilities; onOpened: (a: DataAccess) => void }) {
  const { register, handleSubmit, formState, setError } = useForm<z.infer<typeof openSchema>>({ resolver: zodResolver(openSchema), defaultValues: { reason: "", mode: "view" } });
  const [err, setErr] = useState<string | null>(null);
  const canEdit = !!caps?.canEdit;
  return (
    <Card className="max-w-xl">
      <form
        className="flex flex-col gap-4"
        noValidate
        onSubmit={handleSubmit(async (v) => {
          setErr(null);
          try {
            onOpened(await bff<DataAccess>(`/admin/data/users/${userId}/access`, { method: "POST", body: { reason: v.reason, mode: v.mode, module: "finance" } }));
          } catch (e) {
            if (e instanceof BffError && e.fieldErrors.reason) setError("reason", { message: e.fieldErrors.reason });
            else setErr(e instanceof BffError ? e.message : "Không mở được phiên");
          }
        })}
      >
        <div>
          <h2 className="font-semibold">Mở phiên truy cập dữ liệu tài chính</h2>
          <p className="text-sm text-muted">
            Mọi lượt xem / sửa dữ liệu của {ownerLabel} được ghi nhật ký kèm mục đích và người dùng có thể xem lại. Phiên tự hết hạn sau {caps?.accessMinutes ?? 30} phút.
          </p>
        </div>
        {err && (
          <p role="alert" className="rounded-xl bg-expense/10 px-3 py-2 text-sm text-expense">
            {err}
          </p>
        )}
        <Field label="Mục đích truy cập" error={formState.errors.reason?.message}>
          {(id, d) => <Textarea id={id} aria-describedby={d} aria-invalid={!!formState.errors.reason} rows={3} placeholder="VD: Người dùng nhờ kiểm tra số dư tháng 11 lệch so với ngân hàng" {...register("reason")} />}
        </Field>
        <fieldset className="flex flex-col gap-2 text-sm">
          <legend className="mb-1 font-medium">Chế độ</legend>
          <label className="flex items-center gap-2">
            <input type="radio" value="view" {...register("mode")} /> Chỉ xem
          </label>
          <label className={`flex items-center gap-2 ${canEdit ? "" : "text-muted"}`}>
            <input type="radio" value="edit" disabled={!canEdit} {...register("mode")} /> Xem và sửa giao dịch đơn giản
            {!caps?.writeFeatureEnabled ? " (đang tắt trên máy chủ)" : !canEdit ? " (chưa được cấp quyền sửa)" : ""}
          </label>
        </fieldset>
        <div>
          <Button type="submit" busy={formState.isSubmitting}>
            Mở phiên
          </Button>
        </div>
      </form>
    </Card>
  );
}
