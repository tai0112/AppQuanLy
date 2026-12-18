"use client";

import { Drawer } from "@/components/ui/drawer";
import { Button } from "@/components/ui/button";
import { Badge } from "@/components/ui/states";
import { formatDateTime } from "@/lib/format";
import { canViewImages } from "./api";
import { TxnImages } from "./images";
import { Money } from "./money";
import { canDeleteIn, canEditIn, TYPE_LABEL, type FinanceScope, type Lookups, type Txn } from "./types";

/** Ngăn chi tiết giao dịch (cá nhân + quản trị): mọi trường, ảnh theo quyền, thao tác sửa / xoá theo quyền và trạng thái khoá. */
export function TransactionDetail({
  scope,
  lookups,
  txn,
  onClose,
  onEdit,
  onDelete,
  ownerLabel,
}: {
  scope: FinanceScope;
  lookups: Lookups;
  txn: Txn | null;
  onClose: () => void;
  onEdit: (t: Txn) => void;
  onDelete?: (t: Txn) => void;
  ownerLabel?: string;
}) {
  const t = txn;
  const cat = t?.categoryId ? lookups.categories.find((c) => c.id === t.categoryId) : undefined;
  const parent = cat?.parentId ? lookups.categories.find((c) => c.id === cat.parentId) : undefined;
  const canEdit = !!t && t.editable && canEditIn(scope);
  const canDelete = !!t && !!onDelete && t.editable && canDeleteIn(scope);
  return (
    <Drawer
      open={!!t}
      onClose={onClose}
      title="Chi tiết giao dịch"
      wide
      footer={
        t && (canEdit || canDelete) ? (
          <div className="flex justify-end gap-2">
            {canDelete && (
              <Button variant="secondary" className="text-expense" onClick={() => onDelete?.(t)}>
                Xoá
              </Button>
            )}
            {canEdit && <Button onClick={() => onEdit(t)}>Sửa</Button>}
          </div>
        ) : undefined
      }
    >
      {t && (
        <div className="flex flex-col gap-5 text-sm">
          {ownerLabel && <p className="rounded-xl bg-amber-500/10 px-3 py-2 text-xs">Dữ liệu của {ownerLabel}</p>}
          <div>
            <Badge tone={t.type === 1 ? "red" : t.type === 2 ? "green" : "blue"}>{TYPE_LABEL[t.type]}</Badge>
            <Money
              value={(t.type === 1 ? "-" : t.type === 2 ? "+" : "") + t.amount}
              code={t.currencyCode}
              currencies={lookups.currencies}
              tone={t.type === 1 ? "expense" : t.type === 2 ? "income" : undefined}
              className="mt-2 block text-left text-3xl font-semibold"
            />
          </div>
          <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-2">
            <dt className="text-muted">Thời điểm</dt>
            <dd>{formatDateTime(t.occurredAt)}</dd>
            {t.type === 3 ? (
              <>
                <dt className="text-muted">Từ nguồn</dt>
                <dd>{t.accountName ?? "—"}</dd>
                <dt className="text-muted">Đến nguồn</dt>
                <dd>
                  {t.toAccountName ?? "—"}
                  {t.toAmount && t.toAmount !== t.amount && <Money value={t.toAmount} code={lookups.accounts.find((a) => a.id === t.toAccountId)?.currencyCode ?? t.currencyCode} currencies={lookups.currencies} className="ml-2 text-muted" />}
                </dd>
              </>
            ) : (
              <>
                <dt className="text-muted">Danh mục</dt>
                <dd>{t.categoryName ? (parent ? `${parent.name} › ${t.categoryName}` : t.categoryName) : <span className="text-muted">Chưa phân loại</span>}</dd>
                <dt className="text-muted">Nguồn tiền</dt>
                <dd>{t.accountName ?? "—"}</dd>
              </>
            )}
            <dt className="text-muted">Ghi chú</dt>
            <dd className="whitespace-pre-wrap break-words">{t.note || <span className="text-muted">—</span>}</dd>
            <dt className="text-muted">Tạo lúc</dt>
            <dd>{formatDateTime(t.createdAt)}</dd>
            <dt className="text-muted">Cập nhật</dt>
            <dd>{formatDateTime(t.updatedAt)}</dd>
          </dl>
          {!t.editable && t.lockedReason && <p className="rounded-xl surface-2 px-3 py-2 text-xs">🔒 {t.lockedReason}</p>}
          <section aria-label="Ảnh đính kèm" className="flex flex-col gap-2">
            <h3 className="font-medium">Ảnh {t.imageCount ? `(${t.imageCount})` : ""}</h3>
            {canViewImages(scope) ? <TxnImages key={t.id} scope={scope} txnId={t.id} count={t.imageCount} /> : <p className="text-muted">Bạn chưa được cấp quyền xem ảnh giao dịch của người dùng.</p>}
          </section>
        </div>
      )}
    </Drawer>
  );
}
