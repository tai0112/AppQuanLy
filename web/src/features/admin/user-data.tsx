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
import { AnalysisView } from "@/features/finance/analysis-view";
import { TransactionsView } from "@/features/finance/transactions-view";
import { AccountsView } from "@/features/finance/accounts-view";
import { CategoriesView } from "@/features/finance/categories-view";
import { BudgetsView, useAnalysisBudgets } from "@/features/finance/budgets-view";
import { JarsView } from "@/features/finance/jars-view";
import type { FinanceScope } from "@/features/finance/types";
import { useLookups } from "@/features/finance/api";
import { currentPeriodKey } from "@/lib/period";
import { ALL_TIME, type TxnFilters } from "@/lib/txn-filters";
import { initials } from "@/components/shell/shell";
import { AuditsList } from "./audits-list";
import type { DataAccess, DataCapabilities, DataOwner } from "./types";

type Tab = "transactions" | "overview" | "analysis" | "accounts" | "categories" | "budgets" | "jars" | "audits";

const TAB_LABEL: Record<Tab, string> = {
  transactions: "Lịch sử thu chi",
  overview: "Tổng quan",
  analysis: "Phân tích",
  accounts: "Tài khoản / nguồn tiền",
  categories: "Danh mục",
  budgets: "Ngân sách",
  jars: "Hũ tiết kiệm",
  audits: "Nhật ký truy cập",
};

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
  // Sau khi mở phiên: vào thẳng "Lịch sử thu chi" với "Tất cả thời gian". Kỳ / bộ lọc giữ ở cấp trang → đổi tab rồi quay lại vẫn đúng ngữ cảnh.
  const [tab, setTab] = useState<Tab>("transactions");
  const [filters, setFilters] = useState<TxnFilters>(ALL_TIME);
  // Một kỳ chung cho Tổng quan / Phân tích / Tài khoản / Danh mục của người đang xem (null = kỳ hiện tại theo cài đặt của CHỦ DỮ LIỆU)
  const [periodM, setPeriodM] = useState<string | null>(null);
  // Danh sách mở từ biểu đồ / thẻ: nhớ tab + vị trí cuộn để "Quay lại"
  const [back, setBack] = useState<{ tab: Tab; y: number } | null>(null);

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

  async function exit(to: string) {
    if (access) await bff(`/admin/data/users/${userId}/access/${access.accessId}`, { method: "DELETE" }).catch(() => undefined);
    qc.removeQueries({ queryKey: ["admin", userId] });
    setAccess(null);
    router.push(to);
  }

  if (!can("QUAN_TRI.DU_LIEU_GIAO_DICH_XEM")) return <MissingViewPermission />;
  if (owner.isPending) return <LoadingBlock rows={4} />;
  if (owner.isError) return <ErrorState error={owner.error} onRetry={() => owner.refetch()} />;
  const o = owner.data;
  const ownerLabel = `${o.displayName} (@${o.username})`;
  const edit = access?.mode === "edit";
  const scope: FinanceScope | null = access
    ? {
        kind: "admin",
        ownerId: userId,
        accessId: access.accessId,
        canEdit: edit && access.canEdit,
        canCreate: edit && !!access.canCreate,
        canDelete: edit && !!access.canDelete,
        canViewImages: !!access.canViewImages,
      }
    : null;
  const openList = (f: TxnFilters) => {
    if (tab !== "transactions" && typeof window !== "undefined") setBack({ tab, y: window.scrollY });
    setFilters(f);
    setTab("transactions");
    if (typeof window !== "undefined") window.scrollTo({ top: 0, behavior: "instant" as ScrollBehavior });
  };
  const selectTab = (next: Tab) => {
    setTab(next);
    setBack(null);
  };
  const goBack = () => {
    if (!back) return;
    const { tab: t, y } = back;
    setBack(null);
    setTab(t);
    // Chờ biểu đồ dựng lại (dữ liệu trong cache) rồi cuộn về vị trí cũ
    let tries = 0;
    const id = window.setInterval(() => {
      tries++;
      if (document.documentElement.scrollHeight >= y + window.innerHeight || tries > 30) {
        window.scrollTo({ top: y, behavior: "instant" as ScrollBehavior });
        window.clearInterval(id);
      }
    }, 100);
  };
  const writes = scope?.kind === "admin" ? [scope.canCreate && "thêm", scope.canEdit && "sửa", scope.canDelete && "xoá"].filter(Boolean).join(", ") : "";

  return (
    <div className="flex flex-col gap-4">
      <div className="surface sticky top-16 z-10 rounded-2xl border-l-4 border-l-amber-500 p-4 shadow-sm lg:top-2" role="region" aria-label="Đối tượng đang quản lý">
        <div className="flex flex-wrap items-start justify-between gap-3">
          <div className="flex min-w-0 items-center gap-3">
            <span className="grid size-11 shrink-0 place-items-center rounded-full bg-amber-500/15 font-semibold text-amber-700 dark:text-amber-300" aria-hidden>
              {initials(o.displayName)}
            </span>
            <div className="min-w-0">
              <p className="text-xs text-muted">Đang xem thu chi của</p>
              <p className="truncate text-lg font-semibold" data-testid="owner-name">
                {o.displayName} <span className="font-normal text-muted">@{o.username}</span>
              </p>
              <p className="truncate text-xs text-muted">
                ID {o.id} · {o.emailMasked} {o.isLocked && <Badge tone="red">Đã khoá</Badge>}
              </p>
            </div>
          </div>
          <div className="text-sm sm:text-right">
            <p>
              Người thao tác: <b>{session.displayName}</b> (@{session.username})
            </p>
            {access ? (
              <>
                <p>
                  Chế độ: {edit ? <Badge tone="amber">Xem & ghi ({writes || "—"})</Badge> : <Badge tone="blue">Chỉ xem</Badge>} · hết hạn {formatDateTime(access.expiresAt)}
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
          <Button variant="secondary" size="sm" onClick={() => exit("/admin/finance")}>
            ⇄ Đổi người
          </Button>
          <Button variant="ghost" size="sm" onClick={() => exit("/admin/users")}>
            {access ? "Kết thúc phiên" : "← Về danh sách người dùng"}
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
            setTab("transactions");
            setFilters(ALL_TIME);
          }}
        />
      ) : (
        <>
          <div role="tablist" aria-label="Dữ liệu" className="flex gap-1 overflow-x-auto rounded-xl surface-2 p-1 text-sm">
            {(
              [
                "transactions",
                "overview",
                "analysis",
                "accounts",
                "categories",
                // Kế hoạch: quyền RIÊNG (không suy ra từ quyền xem giao dịch), chỉ đọc
                ...(can("QUAN_TRI.DU_LIEU_NGAN_SACH_XEM") ? ["budgets"] : []),
                ...(can("QUAN_TRI.DU_LIEU_HU_XEM") ? ["jars"] : []),
                ...(can("QUAN_TRI.DU_LIEU_NHAT_KY") ? ["audits"] : []),
              ] as Tab[]
            ).map((k) => (
              <button key={k} role="tab" aria-selected={tab === k} onClick={() => selectTab(k)} className={`min-h-10 whitespace-nowrap rounded-lg px-3 py-1.5 transition-colors ${tab === k ? "surface font-medium shadow-sm" : "text-muted"}`}>
                {TAB_LABEL[k]}
              </button>
            ))}
          </div>
          <div role="tabpanel">
            {tab === "transactions" && (
              <TransactionsView scope={scope} filters={filters} onFilters={setFilters} ownerLabel={ownerLabel} onBack={back ? goBack : undefined} backLabel={back ? TAB_LABEL[back.tab] : undefined} />
            )}
            {tab === "jars" && <JarsView scope={scope} />}
            {tab !== "transactions" && tab !== "audits" && tab !== "jars" && (
              <PeriodState value={periodM} onChange={setPeriodM} scope={scope}>
                {(m, setM) =>
                  tab === "overview" ? (
                    <OverviewView
                      scope={scope}
                      period={m}
                      onPeriod={setM}
                      onOpen={openList}
                      ownerLabel={ownerLabel}
                      onOpenAccounts={() => selectTab("accounts")}
                      onOpenCategories={() => selectTab("categories")}
                      onSearch={() => (setFilters(ALL_TIME), selectTab("transactions"))}
                    />
                  ) : tab === "analysis" ? (
                    <AdminAnalysis scope={scope} m={m} setM={setM} openList={openList} ownerLabel={ownerLabel} onCategories={() => selectTab("categories")} onSearch={() => (setFilters(ALL_TIME), selectTab("transactions"))} />
                  ) : tab === "budgets" ? (
                    <BudgetsView scope={scope} period={m} onPeriod={setM} onOpen={openList} />
                  ) : tab === "accounts" ? (
                    <AccountsView scope={scope} period={m} onPeriod={setM} onOpen={openList} />
                  ) : (
                    <CategoriesView scope={scope} period={m} onPeriod={setM} onOpen={openList} />
                  )
                }
              </PeriodState>
            )}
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
  const canEdit = !!caps?.writeFeatureEnabled && !!(caps?.canEdit || caps?.canCreate || caps?.canDelete);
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
            <input type="radio" value="edit" disabled={!canEdit} {...register("mode")} /> Xem và ghi thu / chi đơn giản
            {!caps?.writeFeatureEnabled
              ? " (đang tắt trên máy chủ)"
              : !canEdit
                ? " (chưa được cấp quyền thêm / sửa / xoá)"
                : ` (${[caps?.canCreate && "thêm", caps?.canEdit && "sửa", caps?.canDelete && "xoá"].filter(Boolean).join(", ")})`}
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

/** Phân tích của người đang xem: biểu đồ ngân sách chỉ khi quản trị viên có quyền xem ngân sách riêng. */
function AdminAnalysis({
  scope,
  m,
  setM,
  openList,
  ownerLabel,
  onCategories,
  onSearch,
}: {
  scope: FinanceScope;
  m: string;
  setM: (m: string) => void;
  openList: (f: TxnFilters) => void;
  ownerLabel: string;
  onCategories: () => void;
  onSearch: () => void;
}) {
  const { can } = useSession();
  const lookups = useLookups(scope);
  const budgets = useAnalysisBudgets(scope, m, lookups.data?.settings.monthStartDay ?? 1, !!lookups.data && can("QUAN_TRI.DU_LIEU_NGAN_SACH_XEM"));
  return <AnalysisView scope={scope} period={m} onPeriod={setM} onOpen={openList} ownerLabel={ownerLabel} onOpenCategories={onCategories} onSearch={onSearch} budgets={budgets} />;
}

/** Kỳ "YYYY-MM" giữ ở cấp trang (null = kỳ hiện tại theo ngày bắt đầu kỳ của CHỦ DỮ LIỆU, không lấy cài đặt của quản trị viên). */
function PeriodState({ value, onChange, scope, children }: { value: string | null; onChange: (m: string) => void; scope: FinanceScope; children: (m: string, set: (m: string) => void) => React.ReactNode }) {
  const lookups = useLookups(scope);
  if (lookups.isPending) return <LoadingBlock rows={5} />;
  if (lookups.isError) return <ErrorState error={lookups.error} onRetry={() => lookups.refetch()} />;
  return <>{children(value ?? currentPeriodKey(lookups.data.settings.monthStartDay), onChange)}</>;
}

/** Thiếu quyền xem: giải thích đây là cấu hình phân quyền (vai trò ADMIN không tự có quyền dữ liệu người dùng). */
export function MissingViewPermission() {
  return (
    <ErrorState
      error={
        new BffError(
          403,
          "FORBIDDEN",
          "Cần quyền QUAN_TRI.DU_LIEU_GIAO_DICH_XEM. Vai trò ADMIN KHÔNG tự có quyền này — người sở hữu hệ thống gán qua Quản trị → Vai trò & phân quyền (thêm _SUA / _TAO / _XOA để ghi, _ANH để xem ảnh), rồi đăng nhập lại hoặc tải lại trang.",
        )
      }
    />
  );
}
