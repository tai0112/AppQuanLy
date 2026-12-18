"use client";

import type { ReactNode } from "react";
import { Drawer } from "./drawer";
import { Button } from "./button";

/** Hộp xác nhận thao tác nhạy cảm: hiện đúng đối tượng + ảnh hưởng trước khi làm. */
export function Confirm({
  open,
  title,
  children,
  confirmLabel,
  danger,
  busy,
  onConfirm,
  onClose,
}: {
  open: boolean;
  title: string;
  children: ReactNode;
  confirmLabel: string;
  danger?: boolean;
  busy?: boolean;
  onConfirm: () => void;
  onClose: () => void;
}) {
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
          <Button variant={danger ? "danger" : "primary"} busy={busy} onClick={onConfirm} data-autofocus>
            {confirmLabel}
          </Button>
        </div>
      }
    >
      <div className="flex flex-col gap-3 text-sm">{children}</div>
    </Drawer>
  );
}
