"use client";

import { useMemo, useState } from "react";
import { useForm, useWatch } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { z } from "zod";
import { useQueryClient } from "@tanstack/react-query";
import { Drawer } from "@/components/ui/drawer";
import { Button } from "@/components/ui/button";
import { Field, Input, Select, Textarea } from "@/components/ui/field";
import { BffError } from "@/lib/bff";
import { currencyInfo, formatDateTime, formatMoney, fromLocalInput, parseMoneyInput, toLocalInput } from "@/lib/format";
import { createTransaction, scopeKey, updateTransaction, uuidv7, type TxnInput } from "./api";
import type { FinanceScope, Lookups, Txn } from "./types";
import { TYPE_LABEL } from "./types";

const schema = z.object({
  type: z.union([z.literal(1), z.literal(2)]),
  amount: z.string().trim().min(1, "Nhập số tiền"),
  accountId: z.string().min(1, "Chọn nguồn tiền"),
  categoryId: z.string().min(1, "Chọn danh mục"),
  occurredAt: z.string().min(1, "Chọn thời điểm"),
  note: z.string().max(2000, "Tối đa 2000 ký tự"),
  reason: z.string().max(500, "Tối đa 500 ký tự"),
});
type FormValues = z.infer<typeof schema>;

/** Thêm / sửa giao dịch thu – chi đơn giản. Quản trị viên: bắt buộc lý do + xem trước / sau rồi mới xác nhận. */
export function TransactionForm({
  scope,
  lookups,
  open,
  initial,
  onClose,
  ownerLabel,
}: {
  scope: FinanceScope;
  lookups: Lookups;
  open: boolean;
  initial: Txn | null;
  onClose: () => void;
  ownerLabel?: string;
}) {
  const qc = useQueryClient();
  const admin = scope.kind === "admin";
  const newId = useMemo(() => (open && !initial ? uuidv7() : ""), [open, initial]);
  const [review, setReview] = useState<TxnInput | null>(null);
  const [conflict, setConflict] = useState<{ current: Txn | null; mine: TxnInput } | null>(null);
  const [version, setVersion] = useState(initial?.version ?? "");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const defaults = (t: Txn | null): FormValues => ({
    type: (t?.type === 2 ? 2 : 1) as 1 | 2,
    amount: t?.amount ?? "",
    accountId: t?.accountId ?? lookups.accounts.find((a) => !a.isArchived)?.id ?? "",
    categoryId: t?.categoryId ?? "",
    occurredAt: toLocalInput(t?.occurredAt ?? new Date().toISOString()),
    note: t?.note ?? "",
    reason: "",
  });
  const form = useForm<FormValues>({ resolver: zodResolver(schema), defaultValues: defaults(initial) });
  const { register, handleSubmit, setError: setFieldError, formState } = form;


  const type = useWatch({ control: form.control, name: "type" });
  const accountId = useWatch({ control: form.control, name: "accountId" });
  const account = lookups.accounts.find((a) => a.id === accountId);
  const cur = currencyInfo(account?.currencyCode ?? lookups.settings.baseCurrency, lookups.currencies);
  const accounts = lookups.accounts.filter((a) => !a.isArchived || a.id === initial?.accountId);
  const cats = lookups.categories.filter((c) => c.type === Number(type));
  const parents = cats.filter((c) => !c.parentId);
  const childrenOf = (id: string) => cats.filter((c) => c.parentId === id);

  function toInput(v: FormValues): TxnInput | null {
    const amount = parseMoneyInput(v.amount, cur.decimals);
    if (!amount || Number(amount) <= 0) {
      setFieldError("amount", { message: "Số tiền không hợp lệ" });
      return null;
    }
    return { type: Number(v.type), amount, accountId: v.accountId, categoryId: v.categoryId, occurredAt: fromLocalInput(v.occurredAt), note: v.note.trim() || null };
  }

  async function save(input: TxnInput, ver: string) {
    setBusy(true);
    setError(null);
    try {
      if (initial) await updateTransaction(scope, initial.id, ver, input, form.getValues("reason").trim());
      else await createTransaction(scope, newId, input, form.getValues("reason").trim());
      await qc.invalidateQueries({ queryKey: scopeKey(scope) });
      onClose();
    } catch (e) {
      if (e instanceof BffError && e.status === 409) {
        const current = ((e.details as { current?: Txn } | null)?.current ?? null) as Txn | null;
        setConflict({ current, mine: input });
        setReview(null);
      } else if (e instanceof BffError && e.status === 422) {
        const fe = e.fieldErrors;
        for (const [k, m] of Object.entries(fe)) if (k in schema.shape) setFieldError(k as keyof FormValues, { message: m });
        setReview(null);
        setError(Object.keys(fe).length ? null : e.message);
      } else setError(e instanceof BffError ? e.message : "Không lưu được");
    } finally {
      setBusy(false);
    }
  }

  const onSubmit = handleSubmit((v) => {
    const input = toInput(v);
    if (!input) return;
    if (admin) {
      if (v.reason.trim().length < 5) {
        setFieldError("reason", { message: "Nhập lý do (tối thiểu 5 ký tự)" });
        return;
      }
      setReview(input);
      return;
    }
    void save(input, version);
  });

  const accName = (id?: string | null) => lookups.accounts.find((a) => a.id === id)?.name ?? "—";
  const catName = (id?: string | null) => lookups.categories.find((c) => c.id === id)?.name ?? "—";
  const fmt = (a: string, code: string) => formatMoney(a, currencyInfo(code, lookups.currencies));

  const diffRows = (before: Txn | null, after: TxnInput): string[][] => [
    ["Loại", before ? (TYPE_LABEL[before.type] ?? "—") : "—", TYPE_LABEL[after.type] ?? "—"],
    ["Số tiền", before ? fmt(before.amount, before.currencyCode) : "—", fmt(after.amount, account?.currencyCode ?? cur.code)],
    ["Nguồn tiền", accName(before?.accountId), accName(after.accountId)],
    ["Danh mục", catName(before?.categoryId), catName(after.categoryId)],
    ["Thời điểm", before ? formatDateTime(before.occurredAt) : "—", formatDateTime(after.occurredAt)],
    ["Ghi chú", before?.note ?? "—", after.note ?? "—"],
  ];

  const title = initial ? (admin ? `Sửa giao dịch của ${ownerLabel ?? "người dùng"}` : "Sửa giao dịch") : admin ? `Thêm thu / chi cho ${ownerLabel ?? "người dùng"}` : "Thêm giao dịch";

  if (conflict)
    return (
      <Drawer open={open} onClose={onClose} title="Giao dịch đã thay đổi ở nơi khác" wide>
        <div className="flex flex-col gap-4 text-sm">
          <p>Trong lúc bạn sửa, giao dịch đã được thay đổi (trên ứng dụng hoặc web khác). Bản dưới đây là bản mới nhất; thay đổi của bạn CHƯA được lưu.</p>
          {conflict.current ? <DiffTable rows={diffRows(conflict.current, conflict.mine)} headers={["", "Bản mới nhất", "Bạn định sửa"]} /> : <p className="font-medium">Giao dịch đã bị xoá.</p>}
          <div className="flex flex-wrap justify-end gap-2">
            <Button variant="secondary" onClick={onClose}>
              Đóng, giữ bản mới
            </Button>
            {conflict.current && (
              <Button
                onClick={() => {
                  setVersion(conflict.current!.version);
                  const mine = conflict.mine;
                  setConflict(null);
                  if (admin) setReview(mine);
                  else void save(mine, conflict.current!.version);
                }}
              >
                Áp dụng thay đổi của tôi lên bản mới
              </Button>
            )}
          </div>
        </div>
      </Drawer>
    );

  if (review)
    return (
      <Drawer
        open={open}
        onClose={() => setReview(null)}
        title={initial ? "Xác nhận sửa dữ liệu người dùng" : "Xác nhận thêm giao dịch cho người dùng"}
        wide
        footer={
          <div className="flex justify-end gap-2">
            <Button variant="secondary" onClick={() => setReview(null)}>
              Quay lại
            </Button>
            <Button busy={busy} onClick={() => save(review, version)} data-autofocus>
              Xác nhận lưu
            </Button>
          </div>
        }
      >
        <div className="flex flex-col gap-3 text-sm">
          <p>
            Bạn đang {initial ? "sửa" : "thêm"} dữ liệu của <b>{ownerLabel}</b>. Thay đổi được ghi nhật ký kèm lý do và đồng bộ về điện thoại của họ.
          </p>
          <DiffTable rows={diffRows(initial, review)} headers={["", "Trước", "Sau"]} />
          <p>
            <span className="text-muted">Lý do: </span>
            {form.getValues("reason")}
          </p>
          {error && (
            <p role="alert" className="text-expense">
              {error}
            </p>
          )}
        </div>
      </Drawer>
    );

  return (
    <Drawer
      open={open}
      onClose={onClose}
      title={title}
      footer={
        <div className="flex justify-end gap-2">
          <Button variant="secondary" onClick={onClose}>
            Huỷ
          </Button>
          <Button type="submit" form="txn-form" busy={busy || formState.isSubmitting}>
            {admin ? "Xem lại" : "Lưu"}
          </Button>
        </div>
      }
    >
      <form id="txn-form" onSubmit={onSubmit} className="flex flex-col gap-4" noValidate>
        {error && (
          <p role="alert" className="rounded-xl bg-expense/10 px-3 py-2 text-sm text-expense">
            {error}
          </p>
        )}
        <fieldset className="grid grid-cols-2 gap-1 rounded-xl surface-2 p-1" aria-label="Loại giao dịch">
          {([1, 2] as const).map((t) => (
            <label key={t} className={`cursor-pointer rounded-lg px-3 py-1.5 text-center text-sm transition-colors ${Number(type) === t ? "surface font-medium shadow-sm" : "text-muted"}`}>
              <input type="radio" value={t} className="sr-only" {...register("type", { valueAsNumber: true, onChange: () => form.setValue("categoryId", "") })} />
              {t === 1 ? "Khoản chi" : "Khoản thu"}
            </label>
          ))}
        </fieldset>
        <Field label={`Số tiền (${cur.code})`} error={formState.errors.amount?.message}>
          {(id, d) => <Input id={id} aria-describedby={d} aria-invalid={!!formState.errors.amount} inputMode="decimal" autoComplete="off" className="money text-lg" data-autofocus {...register("amount")} />}
        </Field>
        <Field label="Nguồn tiền" error={formState.errors.accountId?.message}>
          {(id, d) => (
            <Select id={id} aria-describedby={d} aria-invalid={!!formState.errors.accountId} {...register("accountId")}>
              <option value="">— Chọn —</option>
              {accounts.map((a) => (
                <option key={a.id} value={a.id}>
                  {a.name} ({a.currencyCode}){a.isArchived ? " — đã lưu trữ" : ""}
                </option>
              ))}
            </Select>
          )}
        </Field>
        <Field label="Danh mục" error={formState.errors.categoryId?.message}>
          {(id, d) => (
            <Select id={id} aria-describedby={d} aria-invalid={!!formState.errors.categoryId} {...register("categoryId")}>
              <option value="">— Chọn —</option>
              {parents.map((p) => {
                const kids = childrenOf(p.id);
                return kids.length ? (
                  <optgroup key={p.id} label={p.name}>
                    <option value={p.id}>{p.name}</option>
                    {kids.map((k) => (
                      <option key={k.id} value={k.id}>
                        {p.name} › {k.name}
                      </option>
                    ))}
                  </optgroup>
                ) : (
                  <option key={p.id} value={p.id}>
                    {p.name}
                  </option>
                );
              })}
            </Select>
          )}
        </Field>
        <Field label="Thời điểm" error={formState.errors.occurredAt?.message}>
          {(id, d) => <Input id={id} aria-describedby={d} type="datetime-local" {...register("occurredAt")} />}
        </Field>
        <Field label="Ghi chú" error={formState.errors.note?.message}>
          {(id, d) => <Textarea id={id} aria-describedby={d} rows={3} {...register("note")} />}
        </Field>
        {admin && (
          <Field label={initial ? "Lý do sửa (bắt buộc, ghi nhật ký)" : "Lý do thêm (bắt buộc, ghi nhật ký)"} error={formState.errors.reason?.message}>
            {(id, d) => <Textarea id={id} aria-describedby={d} aria-invalid={!!formState.errors.reason} rows={2} {...register("reason")} />}
          </Field>
        )}
      </form>
    </Drawer>
  );
}

function DiffTable({ rows, headers }: { rows: string[][]; headers: string[] }) {
  return (
    <div className="overflow-x-auto rounded-xl border border-soft">
      <table className="w-full text-sm">
        <thead className="surface-2">
          <tr>
            {headers.map((h, i) => (
              <th key={i} className="px-3 py-2 text-left font-medium">
                {h}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {rows.map(([k, a, b]) => (
            <tr key={k} className={`border-t border-soft ${a !== b ? "bg-amber-500/10" : ""}`}>
              <td className="px-3 py-2 text-muted">{k}</td>
              <td className="px-3 py-2">{a}</td>
              <td className="px-3 py-2 font-medium">{b}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
