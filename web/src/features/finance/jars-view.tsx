"use client";

import { useMemo, useState, type ReactNode } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { ErrorState, LoadingBlock } from "@/components/ui/states";
import { Drawer } from "@/components/ui/drawer";
import { Button } from "@/components/ui/button";
import { Field, Input, Select, Textarea } from "@/components/ui/field";
import { Icon } from "@/components/shell/icons";
import { useMask } from "@/components/shell/shell";
import { BffError } from "@/lib/bff";
import { currencyInfo, formatDateTime, formatMoney, parseMoneyInput, type CurrencyInfo } from "@/lib/format";
import { scopeKey, usePlanLookups, uuidv7 } from "./api";
import { FinanceHeader } from "./finance-header";
import { useRestoreScroll } from "./back-nav";
import { createJar, moveJar, updateJar, useJarLedger, useJars, type Jar, type JarList } from "./plan";
import { MASK, money, Panel, pctText } from "./visual";
import { canWritePlanIn, type FinanceScope } from "./types";

export interface JarsViewProps {
  scope: FinanceScope;
  title?: string;
  subtitle?: ReactNode;
}

type Dialog = { kind: "create" } | { kind: "edit"; jar: Jar } | { kind: "move"; jar: Jar; dir: "deposit" | "withdraw" } | { kind: "ledger"; jar: Jar };

/**
 * Hũ tiết kiệm V4 (mẫu "Hũ tiết kiệm"): thẻ từng hũ với số đã tích lũy, thanh tiến độ, % và mục tiêu. Số dư hũ = tổng lịch sử nạp / rút
 * (không có ô nhập đè số dư như bản demo). Nạp / rút đi qua quy tắc của máy chủ (cùng ứng dụng), mỗi lần mở form một mã thao tác → bấm hai lần /
 * mạng chập chờn không tạo trùng. Quản trị viên: cùng giao diện, chỉ đọc (xem lịch sử, không có nút ghi).
 */
export function JarsView({ scope, title, subtitle }: JarsViewProps) {
  // Tiền tệ theo quyền Hũ (không cần quyền Giao dịch)
  const lookups = usePlanLookups(scope, "jars");
  const q = useJars(scope);
  const [hidden] = useMask();
  const [dialog, setDialog] = useState<Dialog | null>(null);
  const [seq, setSeq] = useState(0);
  const canWrite = canWritePlanIn(scope);
  useRestoreScroll(!!q.data);
  const open = (d: Dialog) => {
    setDialog(d);
    setSeq((n) => n + 1);
  };
  const close = () => setDialog(null);

  const header = (
    <FinanceHeader
      title={title}
      subtitle={subtitle}
      extra={
        canWrite ? (
          <button type="button" className="v4-btn v4-btn-primary" onClick={() => open({ kind: "create" })} data-testid="jar-create">
            <Icon name="plus" />
            <span>Tạo hũ</span>
          </button>
        ) : undefined
      }
    />
  );
  if (q.isPending || lookups.isPending)
    return (
      <div>
        {header}
        <LoadingBlock rows={5} />
      </div>
    );
  if (q.isError || lookups.isError)
    return (
      <div>
        {header}
        <ErrorState error={q.error ?? lookups.error} onRetry={() => (q.refetch(), lookups.refetch())} />
      </div>
    );
  const list = q.data;
  const currencies = lookups.data?.currencies;

  return (
    <div>
      {header}
      {list.jars.length === 0 ? (
        <Panel>
          <div className="v4-empty" data-testid="jar-empty">
            Chưa có hũ tiết kiệm.{canWrite ? " Tạo hũ để đặt mục tiêu và nạp dần từ nguồn tiền." : ""}
          </div>
        </Panel>
      ) : (
        <div className="v4-grid equal">
          {list.jars.map((j) => (
            <JarCard key={j.id} jar={j} cur={currencyInfo(j.currencyCode, currencies)} hidden={hidden} canWrite={canWrite} onAction={open} />
          ))}
        </div>
      )}
      <p className="v4-tip">Số dư hũ là tổng các lần nạp / rút đã ghi (đồng bộ với ứng dụng). Nạp trừ vào nguồn tiền đã chọn, rút cộng lại — không tính là khoản thu / chi.</p>
      {dialog?.kind === "ledger" && <LedgerDrawer key={seq} scope={scope} jar={dialog.jar} currencies={currencies} hidden={hidden} onClose={close} />}
      {canWrite && (dialog?.kind === "create" || dialog?.kind === "edit") && (
        <JarForm key={seq} scope={scope} jar={dialog.kind === "edit" ? dialog.jar : null} baseCurrency={list.baseCurrency} currencies={currencies} onClose={close} />
      )}
      {canWrite && dialog?.kind === "move" && <MoveForm key={seq} scope={scope} jar={dialog.jar} dir={dialog.dir} list={list} currencies={currencies} onClose={close} />}
    </div>
  );
}

function JarCard({ jar: j, cur, hidden, canWrite, onAction }: { jar: Jar; cur: CurrencyInfo; hidden: boolean; canWrite: boolean; onAction: (d: Dialog) => void }) {
  const width = hidden ? 40 : Math.max(0, Math.min(100, j.ratio ?? 0));
  const balance = Number(j.balance);
  return (
    <Panel
      title={
        <>
          {j.name}
          {j.isClosed && <span className="ml-2 align-middle text-xs font-normal text-muted">(đã lưu trữ)</span>}
        </>
      }
      sub="Đã tích lũy"
      action={
        canWrite ? (
          <button type="button" className="v4-link" onClick={() => onAction({ kind: "edit", jar: j })} data-testid={`jar-edit-${j.id}`}>
            Cập nhật
            <Icon name="arrow" size={15} />
          </button>
        ) : undefined
      }
    >
      <div data-testid={`jar-${j.id}`}>
        <p className={`v4-big money mt-[18px] ${balance < 0 ? "text-expense" : ""}`} data-testid={`jar-balance-${j.id}`}>
          {money(j.balance, cur, hidden)}
        </p>
        <span className="v4-track block" aria-hidden>
          <i className={hidden ? "masked-shape" : undefined} style={{ width: `${width}%`, background: "var(--bar)" }} />
        </span>
        <div className="flex items-center justify-between gap-3">
          <b data-testid={`jar-pct-${j.id}`}>{j.ratio === null ? "—" : pctText(j.ratio, hidden)}</b>
          <small className="text-[13px] text-muted">Mục tiêu {money(j.target, cur, hidden)}</small>
        </div>
        {(j.deadline || j.note) && (
          <small className="mt-1 block text-[13px] text-muted [overflow-wrap:anywhere]">
            {[j.deadline ? `Hạn ${new Date(j.deadline + "T00:00:00").toLocaleDateString("vi-VN")}` : null, j.note].filter(Boolean).join(" · ")}
          </small>
        )}
        <div className="mt-3 flex flex-wrap gap-2">
          {canWrite && (
            <>
              <Button size="sm" onClick={() => onAction({ kind: "move", jar: j, dir: "deposit" })} disabled={j.isClosed} title={j.isClosed ? "Hũ đang lưu trữ — bỏ lưu trữ để nạp" : undefined} data-testid={`jar-deposit-${j.id}`}>
                Nạp
              </Button>
              <Button size="sm" variant="secondary" onClick={() => onAction({ kind: "move", jar: j, dir: "withdraw" })} disabled={!(balance > 0)} data-testid={`jar-withdraw-${j.id}`}>
                Rút
              </Button>
            </>
          )}
          <Button size="sm" variant="ghost" onClick={() => onAction({ kind: "ledger", jar: j })} data-testid={`jar-ledger-${j.id}`}>
            Lịch sử ({j.moveCount})
          </Button>
        </div>
      </div>
    </Panel>
  );
}

function LedgerDrawer({ scope, jar, currencies, hidden, onClose }: { scope: FinanceScope; jar: Jar; currencies?: CurrencyInfo[]; hidden: boolean; onClose: () => void }) {
  const q = useJarLedger(scope, jar.id);
  const cur = currencyInfo(jar.currencyCode, currencies);
  return (
    <Drawer open onClose={onClose} title={`Lịch sử · ${jar.name}`} wide>
      {q.isPending ? (
        <LoadingBlock rows={4} />
      ) : q.isError ? (
        <ErrorState error={q.error} onRetry={() => q.refetch()} />
      ) : q.data.moves.length === 0 ? (
        <div className="v4-empty">Chưa có lần nạp / rút nào</div>
      ) : (
        <div data-testid="jar-ledger">
          {q.data.moves.map((m) => {
            const dep = !m.amount.startsWith("-");
            return (
              <div key={m.id} className="v4-item" data-testid="jar-move">
                <span className="min-w-0 flex-1 [overflow-wrap:anywhere]">
                  <b>{dep ? "Nạp vào hũ" : m.linked ? "Chi thực hiện mục tiêu" : "Rút khỏi hũ"}</b>
                  <small>{[formatDateTime(m.occurredAt), m.accountName, m.note].filter(Boolean).join(" · ")}</small>
                </span>
                <span className="text-right">
                  <strong className={dep ? "text-income" : "text-expense"}>{hidden ? MASK : formatMoney(m.amount, cur, { sign: dep })}</strong>
                  <small className="block text-[12px] text-muted">Số dư {money(m.running, cur, hidden)}</small>
                </span>
              </div>
            );
          })}
        </div>
      )}
    </Drawer>
  );
}

function JarForm({ scope, jar, baseCurrency, currencies, onClose }: { scope: FinanceScope; jar: Jar | null; baseCurrency: string; currencies?: CurrencyInfo[]; onClose: () => void }) {
  const qc = useQueryClient();
  const id = useMemo(() => jar?.id ?? uuidv7(), [jar]);
  const cur = currencyInfo(jar?.currencyCode ?? baseCurrency, currencies);
  const [name, setName] = useState(jar?.name ?? "");
  const [target, setTarget] = useState(jar ? formatMoney(jar.target, { ...cur, symbol: "" }).trim() : "");
  const [deadline, setDeadline] = useState(jar?.deadline ?? "");
  const [note, setNote] = useState(jar?.note ?? "");
  const [closed, setClosed] = useState(jar?.isClosed ?? false);
  const [version, setVersion] = useState(jar?.version ?? "");
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    const fe: Record<string, string> = {};
    const amount = parseMoneyInput(target, cur.decimals);
    if (!name.trim()) fe.name = "Nhập tên hũ";
    if (!amount || Number(amount) <= 0) fe.targetAmount = "Nhập mục tiêu lớn hơn 0";
    setErrors(fe);
    if (Object.keys(fe).length) return;
    const v = { name: name.trim(), targetAmount: amount!, deadline: deadline || null, note: note.trim() || null };
    setBusy(true);
    setError(null);
    try {
      if (jar) await updateJar(jar.id, version, { ...v, isClosed: closed, color: jar.color ?? null, icon: jar.icon ?? null });
      else await createJar(id, v);
      await qc.invalidateQueries({ queryKey: scopeKey(scope) });
      onClose();
    } catch (err) {
      if (err instanceof BffError && err.status === 409) {
        const current = (err.details as { current?: Jar } | null)?.current;
        if (current) setVersion(current.version);
        setError(`${err.message}${current ? " Bấm Lưu lần nữa để ghi nội dung đang nhập lên bản mới nhất." : ""}`);
      } else if (err instanceof BffError && err.status === 422 && err.code === "VALIDATION_ERROR" && Object.keys(err.fieldErrors).length) {
        setErrors(err.fieldErrors);
      } else setError(err instanceof BffError ? err.message : "Không lưu được");
    } finally {
      setBusy(false);
    }
  }

  return (
    <Drawer open onClose={onClose} title={jar ? "Cập nhật hũ" : "Tạo hũ tiết kiệm"}>
      <form className="flex flex-col gap-3" onSubmit={submit} noValidate data-testid="jar-form">
        {error && (
          <p role="alert" className="rounded-xl bg-expense/10 px-3 py-2 text-sm text-expense">
            {error}
          </p>
        )}
        <Field label="Tên hũ" error={errors.name}>
          {(fid, d) => <Input id={fid} aria-describedby={d} aria-invalid={!!errors.name} value={name} maxLength={100} onChange={(e) => setName(e.target.value)} data-testid="jar-name" />}
        </Field>
        <Field label={`Mục tiêu (${cur.symbol})`} error={errors.targetAmount}>
          {(fid, d) => (
            <Input id={fid} aria-describedby={d} aria-invalid={!!errors.targetAmount} inputMode="decimal" value={target} onChange={(e) => setTarget(e.target.value)} data-testid="jar-target" />
          )}
        </Field>
        <Field label="Hạn hoàn thành (không bắt buộc)" error={errors.deadline}>
          {(fid) => <Input id={fid} type="date" value={deadline} onChange={(e) => setDeadline(e.target.value)} />}
        </Field>
        <Field label="Ghi chú" error={errors.note}>
          {(fid) => <Textarea id={fid} rows={2} maxLength={1000} value={note} onChange={(e) => setNote(e.target.value)} />}
        </Field>
        {jar && (
          <label className="flex items-center gap-2 text-sm">
            <input type="checkbox" checked={closed} onChange={(e) => setClosed(e.target.checked)} /> Lưu trữ hũ (không nhận nạp thêm)
          </label>
        )}
        <p className="text-[13px] text-muted">{jar ? `Đã tích lũy ${formatMoney(jar.balance, cur)} — chỉ thay đổi qua Nạp / Rút.` : "Số dư bắt đầu từ 0 và chỉ thay đổi qua Nạp / Rút."}</p>
        <div className="flex justify-end gap-2 pt-1">
          <Button type="button" variant="ghost" onClick={onClose}>
            Hủy
          </Button>
          <Button type="submit" busy={busy} data-testid="jar-save">
            {jar ? "Lưu" : "Tạo hũ"}
          </Button>
        </div>
      </form>
    </Drawer>
  );
}

function MoveForm({ scope, jar, dir, list, currencies, onClose }: { scope: FinanceScope; jar: Jar; dir: "deposit" | "withdraw"; list: JarList; currencies?: CurrencyInfo[]; onClose: () => void }) {
  const qc = useQueryClient();
  // Mã thao tác cấp MỘT lần cho mỗi lần mở form: gửi lại (mất mạng / bấm hai lần) không tạo bản ghi thứ hai
  const moveId = useMemo(() => uuidv7(), []);
  const cur = currencyInfo(jar.currencyCode, currencies);
  const accounts = list.accounts.filter((a) => a.currencyCode === jar.currencyCode && !a.isArchived);
  const [kind, setKind] = useState(dir);
  const [amount, setAmount] = useState("");
  const [accountId, setAccountId] = useState(accounts[0]?.id ?? "");
  const [note, setNote] = useState("");
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    if (busy) return;
    const fe: Record<string, string> = {};
    const v = parseMoneyInput(amount, cur.decimals);
    if (!v || Number(v) <= 0) fe.amount = "Nhập số tiền lớn hơn 0";
    if (!accountId) fe.accountId = "Chọn nguồn tiền";
    setErrors(fe);
    if (Object.keys(fe).length) return;
    setBusy(true);
    setError(null);
    try {
      await moveJar(jar.id, { id: moveId, kind, amount: v!, accountId, note: note.trim() || null });
      await qc.invalidateQueries({ queryKey: scopeKey(scope) });
      onClose();
    } catch (err) {
      if (err instanceof BffError && err.status === 422 && err.code === "VALIDATION_ERROR" && Object.keys(err.fieldErrors).length) {
        setErrors(err.fieldErrors);
      } else if (err instanceof BffError && err.code === "JAR_INSUFFICIENT" && typeof (err.details as { balance?: unknown } | null)?.balance === "string") {
        setError(`Vượt số dư — hũ chỉ còn ${formatMoney((err.details as { balance: string }).balance, cur)}`);
      } else setError(err instanceof BffError ? err.message : "Không lưu được");
    } finally {
      setBusy(false);
    }
  }

  return (
    <Drawer open onClose={onClose} title={`${kind === "deposit" ? "Nạp vào" : "Rút khỏi"} ${jar.name}`}>
      <form className="flex flex-col gap-3" onSubmit={submit} noValidate data-testid="jar-move-form">
        {error && (
          <p role="alert" className="rounded-xl bg-expense/10 px-3 py-2 text-sm text-expense" data-testid="jar-move-error">
            {error}
          </p>
        )}
        <div className="grid grid-cols-2 gap-2" role="radiogroup" aria-label="Loại thao tác">
          {(["deposit", "withdraw"] as const).map((k) => (
            <label key={k} className={`flex cursor-pointer items-center justify-center gap-2 rounded-xl border px-3 py-2 text-sm ${kind === k ? "border-brand-500 bg-brand-500/10 font-medium" : "border-soft"}`}>
              <input type="radio" className="sr-only" name="jar-kind" checked={kind === k} onChange={() => setKind(k)} disabled={k === "deposit" && jar.isClosed} />
              {k === "deposit" ? "Nạp" : "Rút"}
            </label>
          ))}
        </div>
        <p className="text-[13px] text-muted">Số dư hiện tại: {formatMoney(jar.balance, cur)}</p>
        <Field label={`Số tiền (${cur.symbol})`} error={errors.amount}>
          {(fid, d) => <Input id={fid} aria-describedby={d} aria-invalid={!!errors.amount} inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} data-testid="jar-amount" />}
        </Field>
        <Field label={kind === "deposit" ? "Lấy tiền từ" : "Chuyển về"} error={errors.accountId}>
          {(fid, d) => (
            <Select id={fid} aria-describedby={d} aria-invalid={!!errors.accountId} value={accountId} onChange={(e) => setAccountId(e.target.value)} data-testid="jar-account">
              {accounts.length === 0 && <option value="">Không có nguồn tiền {jar.currencyCode} đang dùng</option>}
              {accounts.map((a) => (
                <option key={a.id} value={a.id}>
                  {a.name}
                </option>
              ))}
            </Select>
          )}
        </Field>
        <Field label="Ghi chú" error={errors.note}>
          {(fid) => <Input id={fid} maxLength={1000} value={note} onChange={(e) => setNote(e.target.value)} />}
        </Field>
        <div className="flex justify-end gap-2 pt-1">
          <Button type="button" variant="ghost" onClick={onClose}>
            Hủy
          </Button>
          <Button type="submit" busy={busy} data-testid="jar-move-save">
            {kind === "deposit" ? "Nạp" : "Rút"}
          </Button>
        </div>
      </form>
    </Drawer>
  );
}
