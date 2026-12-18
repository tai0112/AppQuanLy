"use client";

import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { PageHeader } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { Button } from "@/components/ui/button";
import { Drawer } from "@/components/ui/drawer";
import { Field, Input, Select } from "@/components/ui/field";
import { Badge, Card, ErrorState, LoadingBlock } from "@/components/ui/states";
import { bff, BffError } from "@/lib/bff";
import type { Module, Operation } from "@/features/admin/types";

export default function OperationsPage() {
  const { can } = useSession();
  const modules = useQuery({ queryKey: ["admin-modules"], queryFn: ({ signal }) => bff<Module[]>("/admin/modules", { signal }), enabled: can("QUAN_TRI.VAI_TRO") });
  const ops = useQuery({ queryKey: ["admin-operations"], queryFn: ({ signal }) => bff<Operation[]>("/admin/operations", { signal }), enabled: can("QUAN_TRI.VAI_TRO") });
  const [edit, setEdit] = useState<Operation | "new" | null>(null);
  const canWrite = can("QUAN_TRI.CHUC_NANG");
  if (!can("QUAN_TRI.VAI_TRO")) return <ErrorState error={new BffError(403, "FORBIDDEN", "Danh sách chức năng cần quyền Vai trò & phân quyền")} />;
  if (modules.isPending || ops.isPending) return <LoadingBlock rows={8} />;
  if (modules.isError || ops.isError) return <ErrorState error={modules.error ?? ops.error} onRetry={() => (modules.refetch(), ops.refetch())} />;
  return (
    <>
      <PageHeader title="Chức năng" subtitle={canWrite ? undefined : "Chỉ xem (cần quyền Chức năng để thêm / sửa)"} actions={canWrite && <Button onClick={() => setEdit("new")}>+ Thêm chức năng</Button>} />
      <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
        {modules.data.map((m) => (
          <Card key={m.id}>
            <h2 className="mb-2 font-semibold">{m.name}</h2>
            <ul className="flex flex-col divide-y divide-[var(--border)] text-sm">
              {ops.data
                .filter((o) => o.moduleId === m.id)
                .map((o) => (
                  <li key={o.id} className="flex items-center justify-between gap-2 py-1.5">
                    <span>
                      {o.name} <span className="text-xs text-muted">{o.code}</span> {!o.isShow && <Badge>Ẩn</Badge>}
                    </span>
                    {canWrite && (
                      <Button variant="ghost" size="sm" onClick={() => setEdit(o)}>
                        Sửa
                      </Button>
                    )}
                  </li>
                ))}
            </ul>
          </Card>
        ))}
      </div>
      <OpForm key={edit === null ? "none" : edit === "new" ? "new" : edit.id} op={edit} modules={modules.data} onClose={() => setEdit(null)} />
    </>
  );
}

function OpForm({ op, modules, onClose }: { op: Operation | "new" | null; modules: Module[]; onClose: () => void }) {
  const qc = useQueryClient();
  const o = op === "new" ? null : op;
  const [v, setV] = useState({ moduleId: o?.moduleId ?? modules[0]?.id ?? "", code: o?.code ?? "", name: o?.name ?? "", route: o?.route ?? "", icon: o?.icon ?? "", sortOrder: o?.sortOrder ?? 0, isShow: o?.isShow ?? true });
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  return (
    <Drawer
      open={!!op}
      onClose={onClose}
      title={o ? "Sửa chức năng" : "Thêm chức năng"}
      footer={
        <div className="flex justify-end gap-2">
          <Button variant="secondary" onClick={onClose}>
            Huỷ
          </Button>
          <Button
            busy={busy}
            onClick={async () => {
              setBusy(true);
              setErr(null);
              try {
                await bff(o ? `/admin/operations/${o.id}` : "/admin/operations", { method: o ? "PUT" : "POST", body: { ...v, parentId: o?.parentId ?? null, route: v.route || null, icon: v.icon || null } });
                await qc.invalidateQueries({ queryKey: ["admin-operations"] });
                onClose();
              } catch (e) {
                setErr(e instanceof BffError ? e.message : "Không lưu được");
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
        {err && (
          <p role="alert" className="text-sm text-expense">
            {err}
          </p>
        )}
        <Field label="Phân hệ">
          {(id) => (
            <Select id={id} value={v.moduleId} onChange={(e) => setV({ ...v, moduleId: e.target.value })}>
              {modules.map((m) => (
                <option key={m.id} value={m.id}>
                  {m.name}
                </option>
              ))}
            </Select>
          )}
        </Field>
        <Field label="Mã" hint="Đổi mã của chức năng đang dùng trong code sẽ làm mất quyền tương ứng">
          {(id) => <Input id={id} value={v.code} onChange={(e) => setV({ ...v, code: e.target.value })} />}
        </Field>
        <Field label="Tên">{(id) => <Input id={id} value={v.name} onChange={(e) => setV({ ...v, name: e.target.value })} />}</Field>
        <Field label="Đường dẫn (app)">{(id) => <Input id={id} value={v.route} onChange={(e) => setV({ ...v, route: e.target.value })} />}</Field>
        <Field label="Biểu tượng">{(id) => <Input id={id} value={v.icon} onChange={(e) => setV({ ...v, icon: e.target.value })} />}</Field>
        <Field label="Thứ tự">{(id) => <Input id={id} type="number" value={v.sortOrder} onChange={(e) => setV({ ...v, sortOrder: Number(e.target.value) })} />}</Field>
        <label className="flex items-center gap-2 text-sm">
          <input type="checkbox" checked={v.isShow} onChange={(e) => setV({ ...v, isShow: e.target.checked })} /> Hiện trên menu
        </label>
      </div>
    </Drawer>
  );
}
