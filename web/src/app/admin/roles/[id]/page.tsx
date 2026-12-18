"use client";

import { use, useMemo, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { PageHeader } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/field";
import { Confirm } from "@/components/ui/confirm";
import { Badge, Card, ErrorState, LoadingBlock } from "@/components/ui/states";
import { bff, BffError } from "@/lib/bff";
import type { Module, Operation, Role } from "@/features/admin/types";

const SENSITIVE = /^QUAN_TRI\.DU_LIEU_/;

/** Ma trận chức năng của một vai trò. Lưu = thay cả tập ids (giữ cả mục đang bị ẩn do lọc); kiểm tra bản mới nhất trước khi lưu. */
export default function RoleMatrix({ params }: { params: Promise<{ id: string }> }) {
  const { id } = use(params);
  const { can } = useSession();
  const qc = useQueryClient();
  const roles = useQuery({ queryKey: ["admin-roles"], queryFn: ({ signal }) => bff<Role[]>("/admin/roles", { signal }), enabled: can("QUAN_TRI.VAI_TRO") });
  const modules = useQuery({ queryKey: ["admin-modules"], queryFn: ({ signal }) => bff<Module[]>("/admin/modules", { signal }), enabled: can("QUAN_TRI.VAI_TRO") });
  const ops = useQuery({ queryKey: ["admin-operations"], queryFn: ({ signal }) => bff<Operation[]>("/admin/operations", { signal }), enabled: can("QUAN_TRI.VAI_TRO") });
  const role = roles.data?.find((r) => r.id === id);
  const [snapshot, setSnapshot] = useState<string[] | null>(null);
  const [sel, setSel] = useState<Set<string>>(new Set());
  const [filter, setFilter] = useState("");
  const [confirm, setConfirm] = useState(false);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  // Chụp bản gốc lần đầu có dữ liệu (điều chỉnh trạng thái trong lúc render)
  if (role && snapshot === null) {
    setSnapshot(role.operationIds);
    setSel(new Set(role.operationIds));
  }
  const added = useMemo(() => (ops.data ?? []).filter((o) => sel.has(o.id) && !snapshot?.includes(o.id)), [ops.data, sel, snapshot]);
  const removed = useMemo(() => (ops.data ?? []).filter((o) => !sel.has(o.id) && snapshot?.includes(o.id)), [ops.data, sel, snapshot]);

  if (!can("QUAN_TRI.VAI_TRO")) return <ErrorState error={new BffError(403, "FORBIDDEN", "Cần quyền Vai trò & phân quyền")} />;
  if (roles.isPending || modules.isPending || ops.isPending) return <LoadingBlock rows={8} />;
  const error = roles.error ?? modules.error ?? ops.error;
  if (error) return <ErrorState error={error} onRetry={() => (roles.refetch(), modules.refetch(), ops.refetch())} />;
  if (!role) return <ErrorState error={new BffError(404, "NOT_FOUND", "Không tìm thấy vai trò")} />;

  const f = filter.trim().toLowerCase();
  const visible = (o: Operation) => !f || o.name.toLowerCase().includes(f) || o.code.toLowerCase().includes(f);

  async function save() {
    setBusy(true);
    setMsg(null);
    try {
      const latest = await bff<Role[]>("/admin/roles");
      const now = latest.find((r) => r.id === id);
      if (now && [...now.operationIds].sort().join() !== [...(snapshot ?? [])].sort().join()) {
        setMsg({ ok: false, text: "Vai trò vừa được người khác thay đổi. Tải lại trang để xem bản mới trước khi lưu." });
        return;
      }
      await bff(`/admin/roles/${id}/operations`, { method: "PUT", body: { ids: [...sel] } });
      await qc.invalidateQueries({ queryKey: ["admin-roles"] });
      setSnapshot([...sel]);
      setMsg({ ok: true, text: "Đã lưu phân quyền" });
    } catch (e) {
      setMsg({ ok: false, text: e instanceof BffError ? e.message : "Không lưu được" });
    } finally {
      setBusy(false);
      setConfirm(false);
    }
  }

  return (
    <>
      <PageHeader
        title={`Phân quyền: ${role.name}`}
        subtitle={`${sel.size} chức năng được chọn`}
        actions={
          <Button disabled={!added.length && !removed.length} onClick={() => setConfirm(true)}>
            Xem thay đổi & lưu
          </Button>
        }
      />
      {msg && (
        <p role="status" className={`mb-3 rounded-xl px-3 py-2 text-sm ${msg.ok ? "bg-income/10 text-income" : "bg-expense/10 text-expense"}`}>
          {msg.text}
        </p>
      )}
      <Input className="mb-4 max-w-sm" placeholder="Lọc chức năng…" value={filter} onChange={(e) => setFilter(e.target.value)} aria-label="Lọc chức năng" />
      <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
        {modules.data!.map((m) => {
          const list = ops.data!.filter((o) => o.moduleId === m.id && visible(o));
          if (!list.length) return null;
          return (
            <Card key={m.id}>
              <fieldset>
                <legend className="mb-2 font-semibold">{m.name}</legend>
                <div className="flex flex-col gap-1.5 text-sm">
                  {list.map((o) => (
                    <label key={o.id} className="flex items-start gap-2">
                      <input
                        type="checkbox"
                        className="mt-1"
                        checked={sel.has(o.id)}
                        onChange={(e) =>
                          setSel((s) => {
                            const n = new Set(s);
                            if (e.target.checked) n.add(o.id);
                            else n.delete(o.id);
                            return n;
                          })
                        }
                      />
                      <span>
                        {o.name} <span className="text-xs text-muted">{o.code}</span> {SENSITIVE.test(o.code) && <Badge tone="amber">Dữ liệu người dùng — nhạy cảm</Badge>}
                      </span>
                    </label>
                  ))}
                </div>
              </fieldset>
            </Card>
          );
        })}
      </div>
      <Confirm open={confirm} title="Lưu phân quyền?" confirmLabel="Lưu" busy={busy} onClose={() => setConfirm(false)} onConfirm={save}>
        <p>
          Vai trò <b>{role.name}</b> · {role.userCount} người dùng bị ảnh hưởng.
        </p>
        {added.length > 0 && <p>Thêm: {added.map((o) => o.name).join(", ")}</p>}
        {removed.length > 0 && <p>Bỏ: {removed.map((o) => o.name).join(", ")}</p>}
        {added.some((o) => SENSITIVE.test(o.code)) && <p className="text-amber-600">Bạn đang cấp quyền truy cập dữ liệu cá nhân của người dùng. Mọi lượt truy cập sẽ được ghi nhật ký.</p>}
      </Confirm>
    </>
  );
}
