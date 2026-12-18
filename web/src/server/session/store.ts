import { randomBytes } from "node:crypto";
import type { AuthPayload, MyPermissions } from "../lintin/types";

/**
 * Phiên web lưu trong bộ nhớ tiến trình Node (bản đầu: một tiến trình). Trình duyệt chỉ giữ cookie ID ngẫu nhiên HttpOnly;
 * access / refresh token KHÔNG bao giờ ra trình duyệt, HTML hay log. Khởi động lại → mọi phiên mất → đăng nhập lại.
 * Trước khi chạy nhiều instance: chuyển sang kho phiên chung + khoá refresh theo phiên (xem docs/web/README).
 */
export interface WebSession {
  readonly id: string;
  readonly userId: string;
  username: string;
  displayName: string;
  access: string;
  accessExp: number;
  refresh: string;
  /** Thế hệ cặp token: tăng mỗi lần refresh. 401 của yêu cầu gửi bằng thế hệ cũ không kích hoạt refresh mới. */
  gen: number;
  readonly csrf: string;
  readonly createdAt: number;
  lastSeen: number;
  destroyed: boolean;
  refreshing?: Promise<boolean>;
  perms?: { value: MyPermissions; at: number };
}

export type RefreshFn = (refreshToken: string) => Promise<AuthPayload | "rejected">;
export type RevokeFn = (refreshToken: string) => Promise<void>;

export class SessionStore {
  private readonly map = new Map<string, WebSession>();

  constructor(
    private readonly opts: { max: number; idleMs: number; now?: () => number },
  ) {}

  private now() {
    return this.opts.now ? this.opts.now() : Date.now();
  }

  get size() {
    return this.map.size;
  }

  create(auth: AuthPayload): WebSession {
    this.sweep();
    if (this.map.size >= this.opts.max) {
      // Đầy: bỏ phiên ít dùng nhất
      let oldest: WebSession | undefined;
      for (const s of this.map.values()) if (!oldest || s.lastSeen < oldest.lastSeen) oldest = s;
      if (oldest) this.destroy(oldest.id);
    }
    const now = this.now();
    const s: WebSession = {
      id: randomBytes(32).toString("base64url"),
      userId: auth.user.id,
      username: auth.user.username,
      displayName: auth.user.displayName,
      access: auth.accessToken,
      accessExp: Date.parse(auth.accessTokenExpiresAt) || now + 5 * 60_000,
      refresh: auth.refreshToken,
      gen: 1,
      csrf: randomBytes(24).toString("base64url"),
      createdAt: now,
      lastSeen: now,
      destroyed: false,
    };
    this.map.set(s.id, s);
    return s;
  }

  get(id: string | undefined): WebSession | undefined {
    if (!id) return undefined;
    const s = this.map.get(id);
    if (!s || s.destroyed) return undefined;
    if (this.now() - s.lastSeen > this.opts.idleMs) {
      this.destroy(id);
      return undefined;
    }
    s.lastSeen = this.now();
    return s;
  }

  destroy(id: string): WebSession | undefined {
    const s = this.map.get(id);
    if (!s) return undefined;
    s.destroyed = true;
    s.perms = undefined;
    this.map.delete(id);
    return s;
  }

  sweep() {
    const now = this.now();
    for (const [id, s] of this.map) if (s.destroyed || now - s.lastSeen > this.opts.idleMs) this.destroy(id);
  }

  /**
   * Làm mới cặp token, MỘT lần cho mọi yêu cầu đồng thời: yêu cầu nào thấy 401 với thế hệ [staleGen] đều chờ cùng một promise.
   * Thế hệ đã đổi (yêu cầu khác vừa refresh xong) → không refresh nữa, dùng token mới. Thay cả cặp token nguyên tử.
   * Refresh bị từ chối → huỷ phiên. Phiên bị đăng xuất trong lúc refresh → không phục hồi, thu hồi refresh token mới.
   */
  async ensureFresh(s: WebSession, staleGen: number, refresh: RefreshFn, revoke: RevokeFn): Promise<boolean> {
    if (s.destroyed) return false;
    if (s.gen !== staleGen) return true;
    if (!s.refreshing) {
      const startGen = s.gen;
      const oldRefresh = s.refresh;
      s.refreshing = (async () => {
        try {
          const r = await refresh(oldRefresh);
          if (r === "rejected") {
            this.destroy(s.id);
            return false;
          }
          if (s.destroyed) {
            await revoke(r.refreshToken).catch(() => undefined);
            return false;
          }
          // Gán một lần (không await ở giữa) → các yêu cầu khác không thấy cặp token nửa cũ nửa mới
          Object.assign(s, {
            access: r.accessToken,
            refresh: r.refreshToken,
            accessExp: Date.parse(r.accessTokenExpiresAt) || this.now() + 5 * 60_000,
            gen: startGen + 1,
          });
          return true;
        } finally {
          s.refreshing = undefined;
        }
      })();
    }
    return s.refreshing;
  }
}
