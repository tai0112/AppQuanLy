"use client";

import Link from "next/link";
import { useState } from "react";
import { useDebounced, usePageFor } from "@/lib/hooks";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { z } from "zod";
import { bff, BffError } from "@/lib/bff";
import { formatDate, formatDateTime } from "@/lib/format";
import { useSession } from "@/components/providers";
import { Button } from "@/components/ui/button";
import { Drawer } from "@/components/ui/drawer";
import { Confirm } from "@/components/ui/confirm";
import { Field, Input } from "@/components/ui/field";
import { Badge, Card, EmptyState, ErrorState, LoadingBlock, Pagination } from "@/components/ui/states";
import type { AdminUser, DataOwner, Paged, Role } from "./types";


const initials = (n: string) =>
  n
    .split(/\s+/)
    .slice(-2)
    .map((x) => x[0]?.toUpperCase())
    .join("");

/** Danh sách người dùng có phân trang thật (GET /admin/users/paged). */
export function UsersManager() {
  const { can } = useSession();
  const [q, setQ] = useState("");
  const dq = useDebounced(q.trim());
  const [page, setPage] = usePageFor(dq);
  const [selected, setSelected] = useState<AdminUser | null>(null);
  const [creating, setCreating] = useState(false);
  const list = useQuery({
    queryKey: ["admin-users", dq, page],
    queryFn: ({ signal }) => bff<Paged<AdminUser>>("/admin/users/paged", { query: { q: dq, page, pageSize: 30 }, signal }),
    placeholderData: (p) => p,
  });
  const roles = useQuery({ queryKey: ["admin-roles"], queryFn: ({ signal }) => bff<Role[]>("/admin/roles", { signal }), enabled: can("QUAN_TRI.VAI_TRO") });
  const roleName = (id: string) => roles.data?.find((r) => r.id === id)?.name;

  return (
    <div className="flex flex-col gap-4">
      <div className="flex flex-wrap gap-2">
        <Input className="max-w-sm" placeholder="Tìm theo tên đăng nhập, email, tên hiển thị…" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Tìm người dùng" />
        <Button onClick={() => setCreating(true)}>+ Tạo tài khoản</Button>
      </div>
      <Card className="p-0 sm:p-0">
        {list.isPending ? (
          <div className="p-4">
            <LoadingBlock rows={6} />
          </div>
        ) : list.isError ? (
          <div className="p-4">
            <ErrorState error={list.error} onRetry={() => list.refetch()} />
          </div>
        ) : list.data.items.length === 0 ? (
          <div className="p-4">
            <EmptyState title="Không tìm thấy người dùng" />
          </div>
        ) : (
          <>
            <ul className="divide-y divide-[var(--border)]">
              {list.data.items.map((u) => (
                <li key={u.id} className="flex items-center hover:bg-black/[0.02] dark:hover:bg-white/[0.03]">
                  <button className="flex min-w-0 flex-1 items-center gap-3 px-4 py-3 text-left" onClick={() => setSelected(u)}>
                    <span className="grid size-9 shrink-0 place-items-center rounded-full bg-brand-500/15 text-sm font-semibold text-brand-600">{initials(u.displayName)}</span>
                    <span className="min-w-0 flex-1">
                      <span className="block truncate font-medium">
                        {u.displayName} <span className="font-normal text-muted">@{u.username}</span>
                      </span>
                      <span className="block truncate text-xs text-muted">
                        {u.email} · tạo {formatDate(u.createdAt)} · {u.lastSeenAt ? `hoạt động ${formatDateTime(u.lastSeenAt)}` : "chưa hoạt động"}
                      </span>
                    </span>
                    <span className="hidden flex-wrap justify-end gap-1 sm:flex">
                      {u.isLocked && <Badge tone="red">Đã khoá</Badge>}
                      {roles.data && u.roleIds.map((r) => <Badge key={r}>{roleName(r) ?? "?"}</Badge>)}
                    </span>
                  </button>
                  {can("QUAN_TRI.DU_LIEU_GIAO_DICH_XEM") && (
                    <Link
                      href={`/admin/users/${u.id}/data`}
                      className="mr-3 inline-flex min-h-10 shrink-0 items-center rounded-xl border border-soft px-3 text-sm font-medium hover:bg-black/5 dark:hover:bg-white/10"
                      aria-label={`Xem thu chi của ${u.displayName}`}
                    >
                      Thu chi
                    </Link>
                  )}
                </li>
              ))}
            </ul>
            <div className="px-4 pb-3">
              <Pagination page={list.data.page} pageSize={list.data.pageSize} total={list.data.totalCount} onPage={setPage} />
            </div>
          </>
        )}
      </Card>
      {/* key: đổi người → dựng lại ngăn (bỏ mật khẩu / lựa chọn của người trước) */}
      <UserDrawer key={selected?.id ?? "none"} user={selected} roles={roles.data} onClose={() => setSelected(null)} />
      <CreateUser key={creating ? "open" : "closed"} open={creating} roles={roles.data} onClose={() => setCreating(false)} />
    </div>
  );
}

function UserDrawer({ user, roles, onClose }: { user: AdminUser | null; roles?: Role[]; onClose: () => void }) {
  const { session, can } = useSession();
  const qc = useQueryClient();
  const [confirm, setConfirm] = useState<null | "lock" | "unlock" | "password" | "roles">(null);
  const [pw, setPw] = useState("");
  const [picked, setPicked] = useState<string[]>(user?.roleIds ?? []);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  if (!user) return <Drawer open={false} onClose={onClose} title="">{null}</Drawer>;
  const self = user.id === session.userId;

  async function run(fn: () => Promise<unknown>, ok: string) {
    setBusy(true);
    setMsg(null);
    try {
      await fn();
      setPw(""); // gửi xong thì không giữ mật khẩu trong form; lỗi thì giữ để sửa / gửi lại
      setMsg({ ok: true, text: ok });
      await qc.invalidateQueries({ queryKey: ["admin-users"] });
      await qc.invalidateQueries({ queryKey: ["admin-roles"] });
    } catch (e) {
      setMsg({ ok: false, text: e instanceof BffError ? e.message : "Thao tác thất bại" });
    } finally {
      setBusy(false);
      setConfirm(null);
    }
  }

  async function saveRoles() {
    // Gán vai trò là THAY CẢ TẬP: kiểm tra bản mới nhất trước khi lưu
    const latest = await bff<Paged<AdminUser>>("/admin/users/paged", { query: { q: user!.username, page: 1, pageSize: 5 } }).catch(() => null);
    const now = latest?.items.find((x) => x.id === user!.id);
    if (now && [...now.roleIds].sort().join() !== [...user!.roleIds].sort().join()) {
      setConfirm(null);
      setMsg({ ok: false, text: "Vai trò của người này vừa được thay đổi ở nơi khác. Đóng và mở lại để xem bản mới rồi gán lại." });
      await qc.invalidateQueries({ queryKey: ["admin-users"] });
      return;
    }
    await run(() => bff(`/admin/users/${user!.id}/roles`, { method: "PUT", body: { ids: picked } }), "Đã cập nhật vai trò");
  }

  const added = picked.filter((r) => !user.roleIds.includes(r));
  const removed = user.roleIds.filter((r) => !picked.includes(r));
  const rn = (id: string) => roles?.find((r) => r.id === id)?.name ?? id;

  return (
    <>
      <Drawer open={!!user} onClose={onClose} title={user.displayName} wide>
        <div className="flex flex-col gap-5 text-sm">
          <div>
            <p className="font-medium">
              @{user.username} {user.isLocked ? <Badge tone="red">Đã khoá</Badge> : <Badge tone="green">Hoạt động</Badge>}
            </p>
            <p className="text-muted">{user.email}</p>
            <p className="text-xs text-muted">ID {user.id}</p>
          </div>
          {msg && (
            <p role="status" className={`rounded-xl px-3 py-2 ${msg.ok ? "bg-income/10 text-income" : "bg-expense/10 text-expense"}`}>
              {msg.text}
            </p>
          )}
          {can("QUAN_TRI.DU_LIEU_GIAO_DICH_XEM") && (
            <Link href={`/admin/users/${user.id}/data`} className="inline-flex w-fit rounded-xl bg-brand-600 px-4 py-2 font-medium text-[var(--brand-fg)] hover:bg-brand-700">
              Xem thu chi →
            </Link>
          )}
          <section className="flex flex-col gap-2">
            <h3 className="font-semibold">Trạng thái</h3>
            {self ? (
              <p className="text-muted">Không thể tự khoá tài khoản của mình.</p>
            ) : (
              <Button variant={user.isLocked ? "secondary" : "danger"} className="w-fit" onClick={() => setConfirm(user.isLocked ? "unlock" : "lock")}>
                {user.isLocked ? "Mở khoá" : "Khoá tài khoản"}
              </Button>
            )}
          </section>
          <section className="flex flex-col gap-2">
            <h3 className="font-semibold">Đặt lại mật khẩu</h3>
            <div className="flex gap-2">
              <Input type="password" autoComplete="new-password" placeholder="Mật khẩu mới (tối thiểu 6 ký tự)" value={pw} onChange={(e) => setPw(e.target.value)} aria-label="Mật khẩu mới" />
              <Button variant="secondary" disabled={pw.length < 6} onClick={() => setConfirm("password")}>
                Đặt lại
              </Button>
            </div>
          </section>
          {can("QUAN_TRI.VAI_TRO") && roles && (
            <section className="flex flex-col gap-2">
              <h3 className="font-semibold">Vai trò</h3>
              <div className="flex flex-col gap-1.5">
                {roles.map((r) => (
                  <label key={r.id} className="flex items-center gap-2">
                    <input type="checkbox" checked={picked.includes(r.id)} onChange={(e) => setPicked((p) => (e.target.checked ? [...p, r.id] : p.filter((x) => x !== r.id)))} />
                    {r.name} <span className="text-xs text-muted">{r.code}</span> {!r.isActive && <Badge>Tắt</Badge>}
                  </label>
                ))}
              </div>
              <Button variant="secondary" className="w-fit" disabled={!added.length && !removed.length} onClick={() => setConfirm("roles")}>
                Lưu vai trò
              </Button>
            </section>
          )}
        </div>
      </Drawer>
      <Confirm
        open={confirm === "lock" || confirm === "unlock"}
        title={confirm === "lock" ? "Khoá tài khoản?" : "Mở khoá tài khoản?"}
        confirmLabel={confirm === "lock" ? "Khoá" : "Mở khoá"}
        danger={confirm === "lock"}
        busy={busy}
        onClose={() => setConfirm(null)}
        onConfirm={() => run(() => bff(`/admin/users/${user.id}/lock`, { method: "POST", body: { locked: confirm === "lock" } }), confirm === "lock" ? "Đã khoá tài khoản" : "Đã mở khoá")}
      >
        <p>
          <b>{user.displayName}</b> (@{user.username})
        </p>
        {confirm === "lock" && <p className="text-muted">Mọi phiên đăng nhập (refresh token) của người này bị thu hồi; ứng dụng đang mở có thể còn dùng được tới khi access token hết hạn (vài phút).</p>}
      </Confirm>
      <Confirm open={confirm === "password"} title="Đặt lại mật khẩu?" confirmLabel="Đặt lại" busy={busy} onClose={() => setConfirm(null)} onConfirm={() => run(() => bff(`/admin/users/${user.id}/password`, { method: "POST", body: { newPassword: pw } }), "Đã đặt lại mật khẩu")}>
        <p>
          Đặt mật khẩu mới cho <b>{user.displayName}</b> (@{user.username}). Mọi phiên đăng nhập của họ bị thu hồi.
        </p>
      </Confirm>
      <Confirm open={confirm === "roles"} title="Thay đổi vai trò?" confirmLabel="Lưu" busy={busy} onClose={() => setConfirm(null)} onConfirm={saveRoles}>
        <p>
          <b>{user.displayName}</b> (@{user.username})
        </p>
        {added.length > 0 && <p>Thêm: {added.map(rn).join(", ")}</p>}
        {removed.length > 0 && <p>Bỏ: {removed.map(rn).join(", ")}</p>}
      </Confirm>
    </>
  );
}

const createSchema = z.object({
  email: z.string().trim().email("Email không hợp lệ"),
  username: z.string().trim().regex(/^[a-z0-9_.]{3,30}$/, "3-30 ký tự: chữ thường, số, _ hoặc ."),
  displayName: z.string().trim().min(1, "Bắt buộc"),
  password: z.string().min(6, "Tối thiểu 6 ký tự"),
});

function CreateUser({ open, roles, onClose }: { open: boolean; roles?: Role[]; onClose: () => void }) {
  const qc = useQueryClient();
  const { register, handleSubmit, formState, setError } = useForm<z.infer<typeof createSchema>>({
    resolver: zodResolver(createSchema),
    defaultValues: { email: "", username: "", displayName: "", password: "" },
  });
  const [roleIds, setRoleIds] = useState<string[]>([]);
  const [err, setErr] = useState<string | null>(null);
  return (
    <Drawer
      open={open}
      onClose={onClose}
      title="Tạo tài khoản"
      footer={
        <div className="flex justify-end gap-2">
          <Button variant="secondary" onClick={onClose}>
            Huỷ
          </Button>
          <Button type="submit" form="create-user" busy={formState.isSubmitting}>
            Tạo
          </Button>
        </div>
      }
    >
      <form
        id="create-user"
        className="flex flex-col gap-3"
        noValidate
        onSubmit={handleSubmit(async (v) => {
          setErr(null);
          try {
            await bff("/admin/users", { method: "POST", body: { ...v, roleIds: roleIds.length ? roleIds : null } });
            await qc.invalidateQueries({ queryKey: ["admin-users"] });
            onClose();
          } catch (e) {
            if (e instanceof BffError) {
              const fe = e.fieldErrors;
              for (const k of ["email", "username", "displayName", "password"] as const) if (fe[k]) setError(k, { message: fe[k] });
              if (!Object.keys(fe).length) setErr(e.message);
            } else setErr("Không tạo được");
            // Giữ nguyên dữ liệu đã nhập (kể cả mật khẩu) để sửa / gửi lại; reset() ở đây còn xoá luôn lỗi theo trường vừa đặt
          }
        })}
      >
        {err && (
          <p role="alert" className="rounded-xl bg-expense/10 px-3 py-2 text-sm text-expense">
            {err}
          </p>
        )}
        <Field label="Email" error={formState.errors.email?.message}>{(id, d) => <Input id={id} aria-describedby={d} {...register("email")} />}</Field>
        <Field label="Tên đăng nhập" error={formState.errors.username?.message}>{(id, d) => <Input id={id} aria-describedby={d} {...register("username")} />}</Field>
        <Field label="Tên hiển thị" error={formState.errors.displayName?.message}>{(id, d) => <Input id={id} aria-describedby={d} {...register("displayName")} />}</Field>
        <Field label="Mật khẩu" error={formState.errors.password?.message}>{(id, d) => <Input id={id} aria-describedby={d} type="password" autoComplete="new-password" {...register("password")} />}</Field>
        {roles ? (
          <fieldset className="flex flex-col gap-1.5 text-sm">
            <legend className="mb-1 font-medium">Vai trò (bỏ trống = vai trò mặc định)</legend>
            {roles.map((r) => (
              <label key={r.id} className="flex items-center gap-2">
                <input type="checkbox" checked={roleIds.includes(r.id)} onChange={(e) => setRoleIds((p) => (e.target.checked ? [...p, r.id] : p.filter((x) => x !== r.id)))} /> {r.name}
              </label>
            ))}
          </fieldset>
        ) : (
          <p className="text-xs text-muted">Tài khoản nhận vai trò mặc định (bạn không có quyền Vai trò để chọn).</p>
        )}
      </form>
    </Drawer>
  );
}

/** Người chỉ có quyền xem dữ liệu (không có quyền Người dùng): tìm chủ dữ liệu với trường tối thiểu. */
export function OwnersSearch() {
  const [q, setQ] = useState("");
  const dq = useDebounced(q.trim());
  const list = useQuery({ queryKey: ["data-owners", dq], queryFn: ({ signal }) => bff<DataOwner[]>("/admin/data/owners", { query: { q: dq }, signal }), placeholderData: (p) => p });
  return (
    <div className="flex flex-col gap-4">
      <Input className="max-w-sm" placeholder="Tìm theo tên đăng nhập, email, tên hiển thị hoặc ID…" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Tìm người dùng" />
      <Card className="p-0 sm:p-0">
        {list.isPending ? (
          <div className="p-4">
            <LoadingBlock />
          </div>
        ) : list.isError ? (
          <div className="p-4">
            <ErrorState error={list.error} onRetry={() => list.refetch()} />
          </div>
        ) : list.data.length === 0 ? (
          <div className="p-4">
            <EmptyState title="Không tìm thấy" />
          </div>
        ) : (
          <ul className="divide-y divide-[var(--border)]">
            {list.data.map((o) => (
              <li key={o.id} className="flex items-center justify-between gap-3 px-4 py-3">
                <div className="min-w-0">
                  <p className="truncate font-medium">
                    {o.displayName} <span className="font-normal text-muted">@{o.username}</span> {o.isLocked && <Badge tone="red">Đã khoá</Badge>}
                  </p>
                  <p className="truncate text-xs text-muted">
                    {o.emailMasked} · ID {o.id}
                  </p>
                </div>
                <Link href={`/admin/users/${o.id}/data`} className="shrink-0 rounded-xl bg-brand-600 px-3 py-1.5 text-sm font-medium text-[var(--brand-fg)] hover:bg-brand-700">
                  Xem thu chi
                </Link>
              </li>
            ))}
          </ul>
        )}
      </Card>
      {list.data?.length === 50 && <p className="text-sm text-muted">Hiển thị tối đa 50 kết quả, hãy thu hẹp tìm kiếm.</p>}
    </div>
  );
}
