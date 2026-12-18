"use client";

import Link from "next/link";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { PageHeader } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { Button } from "@/components/ui/button";
import { Drawer } from "@/components/ui/drawer";
import { Confirm } from "@/components/ui/confirm";
import { Field, Input, Textarea } from "@/components/ui/field";
import { Badge, Card, ErrorState, LoadingBlock } from "@/components/ui/states";
import { bff, BffError } from "@/lib/bff";
import type { Role } from "@/features/admin/types";

export default function RolesPage() {
  const { can } = useSession();
  const qc = useQueryClient();
  const roles = useQuery({ queryKey: ["admin-roles"], queryFn: ({ signal }) => bff<Role[]>("/admin/roles", { signal }), enabled: can("QUAN_TRI.VAI_TRO") });
  const [edit, setEdit] = useState<Role | "new" | null>(null);
  const [del, setDel] = useState<Role | null>(null);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  if (!can("QUAN_TRI.VAI_TRO")) return <ErrorState error={new BffError(403, "FORBIDDEN", "Cần quyền Vai trò & phân quyền")} />;
  return (
    <>
      <PageHeader title="Vai trò & phân quyền" actions={<Button onClick={() => setEdit("new")}>+ Thêm vai trò</Button>} />
      {err && (
        <p role="alert" className="mb-3 rounded-xl bg-expense/10 px-3 py-2 text-sm text-expense">
          {err}
        </p>
      )}
      <Card className="p-0 sm:p-0">
        {roles.isPending ? (
          <div className="p-4">
            <LoadingBlock />
          </div>
        ) : roles.isError ? (
          <div className="p-4">
            <ErrorState error={roles.error} onRetry={() => roles.refetch()} />
          </div>
        ) : (
          <ul className="divide-y divide-[var(--border)]">
            {roles.data.map((r) => (
              <li key={r.id} className="flex flex-wrap items-center justify-between gap-3 px-4 py-3">
                <div className="min-w-0">
                  <p className="font-medium">
                    {r.name} <span className="text-xs text-muted">{r.code}</span>
                  </p>
                  <p className="flex flex-wrap gap-1 text-xs text-muted">
                    {r.isSystem && <Badge tone="blue">Hệ thống</Badge>}
                    {r.isDefault && <Badge tone="green">Mặc định khi đăng ký</Badge>}
                    {!r.isActive && <Badge tone="red">Tắt</Badge>}
                    <span>
                      {r.userCount} người · {r.operationIds.length} chức năng
                    </span>
                  </p>
                </div>
                <div className="flex gap-1">
                  <Link href={`/admin/roles/${r.id}`} className="rounded-xl px-3 py-1.5 text-sm hover:bg-black/5 dark:hover:bg-white/10">
                    Phân quyền
                  </Link>
                  <Button variant="ghost" size="sm" onClick={() => setEdit(r)}>
                    Sửa
                  </Button>
                  {!r.isSystem && (
                    <Button variant="ghost" size="sm" onClick={() => setDel(r)}>
                      Xoá
                    </Button>
                  )}
                </div>
              </li>
            ))}
          </ul>
        )}
      </Card>
      <RoleForm key={edit === null ? "none" : edit === "new" ? "new" : edit.id} role={edit} onClose={() => setEdit(null)} />
      <Confirm
        open={!!del}
        title="Xoá vai trò?"
        confirmLabel="Xoá"
        danger
        busy={busy}
        onClose={() => setDel(null)}
        onConfirm={async () => {
          setBusy(true);
          setErr(null);
          try {
            await bff(`/admin/roles/${del!.id}`, { method: "DELETE" });
            await qc.invalidateQueries({ queryKey: ["admin-roles"] });
          } catch (e) {
            setErr(e instanceof BffError ? e.message : "Không xoá được");
          } finally {
            setBusy(false);
            setDel(null);
          }
        }}
      >
        {del && (
          <p>
            Vai trò <b>{del.name}</b> sẽ bị gỡ khỏi {del.userCount} người dùng; họ mất các chức năng chỉ có từ vai trò này.
          </p>
        )}
      </Confirm>
    </>
  );
}

function RoleForm({ role, onClose }: { role: Role | "new" | null; onClose: () => void }) {
  const qc = useQueryClient();
  const r = role === "new" ? null : role;
  const [v, setV] = useState({ code: r?.code ?? "", name: r?.name ?? "", description: r?.description ?? "", isActive: r?.isActive ?? true, isDefault: r?.isDefault ?? false });
  const [err, setErr] = useState<Record<string, string>>({});
  const [busy, setBusy] = useState(false);
  return (
    <Drawer
      open={!!role}
      onClose={onClose}
      title={r ? `Sửa vai trò ${r.name}` : "Thêm vai trò"}
      footer={
        <div className="flex justify-end gap-2">
          <Button variant="secondary" onClick={onClose}>
            Huỷ
          </Button>
          <Button
            busy={busy}
            onClick={async () => {
              setBusy(true);
              setErr({});
              try {
                await bff(r ? `/admin/roles/${r.id}` : "/admin/roles", { method: r ? "PUT" : "POST", body: v });
                await qc.invalidateQueries({ queryKey: ["admin-roles"] });
                onClose();
              } catch (e) {
                setErr(e instanceof BffError ? { ...e.fieldErrors, _: Object.keys(e.fieldErrors).length ? "" : e.message } : { _: "Không lưu được" });
              } finally {
                setBusy(false);
              }
            }}
          >
            Lưu
          </Button>
        </div>
      }
    >
      <div className="flex flex-col gap-3">
        {err._ && (
          <p role="alert" className="text-sm text-expense">
            {err._}
          </p>
        )}
        <Field label="Mã" error={err.code} hint={r?.isSystem ? "Vai trò hệ thống: không đổi mã" : "Chữ in hoa, không dấu"}>
          {(id) => <Input id={id} value={v.code} disabled={r?.isSystem} onChange={(e) => setV({ ...v, code: e.target.value })} />}
        </Field>
        <Field label="Tên" error={err.name}>{(id) => <Input id={id} value={v.name} onChange={(e) => setV({ ...v, name: e.target.value })} />}</Field>
        <Field label="Mô tả">{(id) => <Textarea id={id} rows={2} value={v.description} onChange={(e) => setV({ ...v, description: e.target.value })} />}</Field>
        <label className="flex items-center gap-2 text-sm">
          <input type="checkbox" checked={v.isActive || !!r?.isSystem} disabled={r?.isSystem} onChange={(e) => setV({ ...v, isActive: e.target.checked })} /> Đang hoạt động
        </label>
        <label className="flex items-center gap-2 text-sm">
          <input type="checkbox" checked={v.isDefault} onChange={(e) => setV({ ...v, isDefault: e.target.checked })} /> Gán mặc định khi đăng ký
        </label>
      </div>
    </Drawer>
  );
}
