"use client";

import { useCallback, useEffect, useRef, useState, type PointerEvent as RPointerEvent } from "react";
import { BffError } from "@/lib/bff";
import { Button } from "@/components/ui/button";
import { ErrorState, Skeleton } from "@/components/ui/states";
import { fetchTxnImage, useTxnImages } from "./api";
import type { FinanceScope, TxnImage } from "./types";

type Store = (id: string) => Promise<string>;

/**
 * Kho ảnh của MỘT giao dịch trong MỘT phạm vi: mỗi ảnh tải một lần qua BFF → object URL dùng chung cho thumbnail + trình xem.
 * Đóng ngăn / đổi giao dịch / đổi chủ dữ liệu / hết phiên (component bị gỡ) → huỷ yêu cầu đang chạy và thu hồi mọi object URL.
 */
function useImageStore(scope: FinanceScope, txnId: string): Store {
  const ref = useRef(new Map<string, { p: Promise<string>; ctrl: AbortController; url?: string }>());
  const scopeId = scope.kind === "me" ? scope.userId : `${scope.ownerId}|${scope.accessId}`;
  useEffect(() => {
    const map = ref.current;
    return () => {
      for (const v of map.values()) {
        v.ctrl.abort();
        if (v.url) URL.revokeObjectURL(v.url);
      }
      map.clear();
    };
  }, [scopeId, txnId]);
  return useCallback(
    (id: string) => {
      const map = ref.current;
      const hit = map.get(id);
      if (hit) return hit.p;
      const ctrl = new AbortController();
      const entry: { p: Promise<string>; ctrl: AbortController; url?: string } = { ctrl, p: Promise.resolve("") };
      entry.p = fetchTxnImage(scope, txnId, id, ctrl.signal).then((blob) => {
        if (ctrl.signal.aborted) throw new DOMException("aborted", "AbortError");
        entry.url = URL.createObjectURL(blob);
        return entry.url;
      });
      entry.p.catch(() => map.get(id) === entry && map.delete(id)); // lỗi → cho phép thử lại
      map.set(id, entry);
      return entry.p;
    },
    // eslint-disable-next-line react-hooks/exhaustive-deps -- kho gắn với (phạm vi, giao dịch); scope đổi đối tượng mỗi lần render
    [scopeId, txnId],
  );
}

type ImgState = { id: string; url?: string; error?: unknown };

/** Tải một ảnh khi cần (enabled); kết quả đến muộn của ảnh trước bị bỏ qua. */
function useImage(store: Store, id: string, enabled: boolean, retry: number) {
  const [s, setS] = useState<ImgState | null>(null);
  useEffect(() => {
    if (!enabled) return;
    let alive = true;
    store(id).then(
      (url) => alive && setS({ id, url }),
      (error) => alive && !(error instanceof DOMException && error.name === "AbortError") && setS({ id, error }),
    );
    return () => {
      alive = false;
    };
  }, [store, id, enabled, retry]);
  return s?.id === id ? s : null;
}

function useInView<T extends Element>() {
  const ref = useRef<T>(null);
  const [seen, setSeen] = useState(false);
  useEffect(() => {
    const el = ref.current;
    if (!el || seen) return;
    const io = new IntersectionObserver((es) => es.some((e) => e.isIntersecting) && setSeen(true), { rootMargin: "120px" });
    io.observe(el);
    return () => io.disconnect();
  }, [seen]);
  return [ref, seen] as const;
}

const errorText = (e: unknown) =>
  e instanceof BffError
    ? e.status === 410
      ? "Tệp không còn trên máy chủ"
      : e.status === 404
        ? "Ảnh không còn khả dụng"
        : e.status === 422
          ? "Tệp hỏng hoặc sai định dạng"
          : e.code === "OFFLINE"
            ? "Mất kết nối"
            : e.status === 403 || e.code === "ACCESS_REQUIRED"
              ? "Không có quyền xem"
              : "Không tải được ảnh"
    : "Không tải được ảnh";

/** Khu ảnh trong ngăn chi tiết: lưới thumbnail (tải khi hiện ra), bấm để mở trình xem lớn. */
export function TxnImages({ scope, txnId, count }: { scope: FinanceScope; txnId: string; count?: number | null }) {
  const list = useTxnImages(scope, txnId, count !== 0);
  const store = useImageStore(scope, txnId);
  const [open, setOpen] = useState<number | null>(null);
  if (count === 0) return <p className="text-sm text-muted">Giao dịch không có ảnh.</p>;
  if (list.isPending)
    return (
      <div className="grid grid-cols-3 gap-2">
        {Array.from({ length: Math.min(count ?? 3, 6) }, (_, i) => (
          <Skeleton key={i} className="aspect-square w-full" />
        ))}
      </div>
    );
  if (list.isError) return <ErrorState error={list.error} onRetry={() => list.refetch()} />;
  const imgs = list.data;
  if (!imgs.length) return <p className="text-sm text-muted">Giao dịch không có ảnh (hoặc ảnh chưa đồng bộ lên máy chủ).</p>;
  return (
    <>
      <ul className="grid grid-cols-3 gap-2" aria-label={`${imgs.length} ảnh`}>
        {imgs.map((im, i) => (
          <li key={im.id}>
            <Thumb store={store} image={im} index={i} total={imgs.length} onOpen={() => setOpen(i)} />
          </li>
        ))}
      </ul>
      {open !== null && <Lightbox store={store} images={imgs} index={open} onIndex={setOpen} onClose={() => setOpen(null)} />}
    </>
  );
}

function Thumb({ store, image, index, total, onOpen }: { store: Store; image: TxnImage; index: number; total: number; onOpen: () => void }) {
  const [ref, seen] = useInView<HTMLButtonElement>();
  const [retry, setRetry] = useState(0);
  const s = useImage(store, image.id, seen && image.available, retry);
  const [broken, setBroken] = useState(false);
  return (
    <button
      ref={ref}
      type="button"
      onClick={s?.error ? () => setRetry((n) => n + 1) : onOpen}
      className="group relative grid aspect-square w-full place-items-center overflow-hidden rounded-xl border border-soft surface-2 text-xs text-muted"
      aria-label={s?.error ? `Ảnh ${index + 1}: ${errorText(s.error)} — bấm để thử lại` : `Xem ảnh ${index + 1} / ${total}`}
    >
      {!image.available ? (
        <span className="px-2 text-center">Tệp không còn trên máy chủ</span>
      ) : s?.error ? (
        <span className="px-2 text-center">{errorText(s.error)} · Thử lại</span>
      ) : s?.url && !broken ? (
        // eslint-disable-next-line @next/next/no-img-element -- object URL cục bộ, không qua tối ưu ảnh của Next
        <img src={s.url} alt="" className="size-full object-cover transition-transform duration-200 group-hover:scale-105" onError={() => setBroken(true)} />
      ) : broken ? (
        <span className="px-2 text-center">Trình duyệt không hiển thị được định dạng này ({image.mimeType.replace("image/", "").toUpperCase()})</span>
      ) : (
        <Skeleton className="size-full" />
      )}
    </button>
  );
}

/** Trình xem ảnh lớn: vừa khung, phóng to / thu nhỏ, kéo khi phóng, vuốt / mũi tên chuyển ảnh, Esc đóng, giữ focus trong hộp và trả focus khi đóng. */
function Lightbox({ store, images, index, onIndex, onClose }: { store: Store; images: TxnImage[]; index: number; onIndex: (i: number) => void; onClose: () => void }) {
  const im = images[index]!;
  const [retry, setRetry] = useState(0);
  const s = useImage(store, im.id, im.available, retry);
  const [view, setView] = useState({ id: im.id, zoom: 1, x: 0, y: 0 });
  const [broken, setBroken] = useState<string | null>(null);
  const box = useRef<HTMLDivElement>(null);
  const drag = useRef<{ x: number; y: number; ox: number; oy: number; moved: boolean } | null>(null);
  // đổi ảnh → về vừa khung (điều chỉnh khi render, không qua effect)
  const v = view.id === im.id ? view : { id: im.id, zoom: 1, x: 0, y: 0 };
  if (v !== view) setView(v);
  const go = useCallback((d: number) => onIndex((index + d + images.length) % images.length), [index, images.length, onIndex]);
  const zoomBy = (f: number) => setView((cur) => ({ ...cur, zoom: Math.min(4, Math.max(1, cur.zoom * f)), ...(cur.zoom * f <= 1 ? { x: 0, y: 0 } : {}) }));

  useEffect(() => {
    const restore = document.activeElement as HTMLElement | null;
    box.current?.querySelector<HTMLElement>("[data-autofocus]")?.focus();
    const prevOverflow = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    return () => {
      document.body.style.overflow = prevOverflow;
      restore?.focus?.();
    };
  }, []);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      // Trình xem nằm trên ngăn chi tiết: chặn phím tới ngăn bên dưới (Esc / Tab của ngăn)
      e.stopPropagation();
      if (e.key === "Escape") {
        onClose();
      } else if (e.key === "ArrowRight" && images.length > 1) go(1);
      else if (e.key === "ArrowLeft" && images.length > 1) go(-1);
      else if (e.key === "+" || e.key === "=") zoomBy(1.5);
      else if (e.key === "-") zoomBy(1 / 1.5);
      else if (e.key === "Tab" && box.current) {
        const items = [...box.current.querySelectorAll<HTMLElement>("button:not([disabled])")];
        if (!items.length) return;
        const first = items[0]!;
        const last = items[items.length - 1]!;
        if (e.shiftKey && document.activeElement === first) {
          e.preventDefault();
          last.focus();
        } else if (!e.shiftKey && document.activeElement === last) {
          e.preventDefault();
          first.focus();
        }
      }
    };
    // capture: Esc đóng trình xem trước, không đóng luôn ngăn chi tiết bên dưới
    document.addEventListener("keydown", onKey, true);
    return () => document.removeEventListener("keydown", onKey, true);
  }, [go, onClose, images.length]);

  const onDown = (e: RPointerEvent) => {
    drag.current = { x: e.clientX, y: e.clientY, ox: v.x, oy: v.y, moved: false };
    (e.target as Element).setPointerCapture?.(e.pointerId);
  };
  const onMove = (e: RPointerEvent) => {
    const d = drag.current;
    if (!d) return;
    const dx = e.clientX - d.x;
    const dy = e.clientY - d.y;
    if (Math.abs(dx) + Math.abs(dy) > 4) d.moved = true;
    if (v.zoom > 1) setView({ ...v, x: d.ox + dx, y: d.oy + dy });
  };
  const onUp = (e: RPointerEvent) => {
    const d = drag.current;
    drag.current = null;
    if (!d || v.zoom > 1) return;
    const dx = e.clientX - d.x;
    if (Math.abs(dx) > 50 && Math.abs(dx) > Math.abs(e.clientY - d.y) && images.length > 1) go(dx < 0 ? 1 : -1); // vuốt
  };

  return (
    <div ref={box} className="fixed inset-0 z-[60] flex flex-col bg-black/90 text-white anim-fade" role="dialog" aria-modal="true" aria-label={`Ảnh ${index + 1} / ${images.length}`}>
      <div className="flex items-center justify-between gap-2 p-3 text-sm">
        <span aria-live="polite">
          Ảnh {index + 1} / {images.length}
        </span>
        <div className="flex gap-1">
          <LbButton onClick={() => zoomBy(1 / 1.5)} disabled={v.zoom <= 1} label="Thu nhỏ">
            −
          </LbButton>
          <span className="grid w-12 place-items-center tabular-nums">{Math.round(v.zoom * 100)}%</span>
          <LbButton onClick={() => zoomBy(1.5)} disabled={v.zoom >= 4} label="Phóng to">
            +
          </LbButton>
          <LbButton onClick={onClose} label="Đóng (Esc)" autoFocus>
            ✕
          </LbButton>
        </div>
      </div>
      <div
        className="relative flex flex-1 items-center justify-center overflow-hidden"
        onPointerDown={onDown}
        onPointerMove={onMove}
        onPointerUp={onUp}
        onPointerCancel={() => (drag.current = null)}
        onWheel={(e) => zoomBy(e.deltaY < 0 ? 1.15 : 1 / 1.15)}
        onDoubleClick={() => setView({ ...v, zoom: v.zoom > 1 ? 1 : 2, x: 0, y: 0 })}
        style={{ cursor: v.zoom > 1 ? "grab" : "default" }}
      >
        {!im.available ? (
          <p>Tệp không còn trên máy chủ.</p>
        ) : s?.error ? (
          <div className="flex flex-col items-center gap-3">
            <p>{errorText(s.error)}</p>
            <Button variant="secondary" size="sm" onClick={() => setRetry((n) => n + 1)}>
              Thử lại
            </Button>
          </div>
        ) : s?.url && broken !== im.id ? (
          // eslint-disable-next-line @next/next/no-img-element -- object URL cục bộ
          <img
            src={s.url}
            alt={im.caption ?? `Ảnh ${index + 1} của giao dịch`}
            draggable={false}
            className="lightbox-img max-h-full max-w-full select-none object-contain"
            style={{ transform: `translate(${v.x}px, ${v.y}px) scale(${v.zoom})`, imageOrientation: "from-image" }}
            onError={() => setBroken(im.id)}
          />
        ) : broken === im.id ? (
          <p className="px-6 text-center">Trình duyệt không hiển thị được định dạng {im.mimeType.replace("image/", "").toUpperCase()}.</p>
        ) : (
          <span className="size-8 animate-spin rounded-full border-2 border-white border-t-transparent" role="status" aria-label="Đang tải ảnh" />
        )}
        {images.length > 1 && (
          <>
            <LbButton onClick={() => go(-1)} label="Ảnh trước (←)" className="absolute left-2 top-1/2 -translate-y-1/2">
              ‹
            </LbButton>
            <LbButton onClick={() => go(1)} label="Ảnh sau (→)" className="absolute right-2 top-1/2 -translate-y-1/2">
              ›
            </LbButton>
          </>
        )}
      </div>
      {im.caption && <p className="p-3 text-center text-sm">{im.caption}</p>}
    </div>
  );
}

function LbButton({ children, label, onClick, disabled, className = "", autoFocus }: { children: React.ReactNode; label: string; onClick: () => void; disabled?: boolean; className?: string; autoFocus?: boolean }) {
  return (
    <button
      type="button"
      aria-label={label}
      title={label}
      onClick={(e) => (e.stopPropagation(), onClick())}
      onPointerDown={(e) => e.stopPropagation()}
      disabled={disabled}
      data-autofocus={autoFocus || undefined}
      className={`grid size-11 place-items-center rounded-full bg-white/10 text-xl hover:bg-white/20 disabled:opacity-40 ${className}`}
    >
      {children}
    </button>
  );
}
