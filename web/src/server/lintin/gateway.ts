import type { AuthPayload, MyPermissions, UpstreamResult } from "./types";
import { callUpstream, type FetchLike, type UpstreamRequest } from "./upstream";
import { SessionStore, type WebSession } from "../session/store";

export type CallResult = UpstreamResult | { expired: true };

/**
 * Lớp gọi API .NET thay mặt một phiên web: tự làm mới token (một lần cho nhiều yêu cầu đồng thời), thử lại tối đa MỘT lần
 * khi chắc chắn yêu cầu bị chặn trước khi xử lý (401 kèm WWW-Authenticate: Bearer). Không tự gửi lại thao tác ghi trong trường hợp khác.
 */
export class Gateway {
  constructor(
    readonly store: SessionStore,
    private readonly deps: { base: () => string; timeoutMs: () => number; fetchImpl?: FetchLike; now?: () => number },
  ) {}

  private now() {
    return this.deps.now ? this.deps.now() : Date.now();
  }

  raw(req: UpstreamRequest) {
    return callUpstream(this.deps.base(), req, { fetchImpl: this.deps.fetchImpl, timeoutMs: this.deps.timeoutMs() });
  }

  private refreshFn = async (refreshToken: string): Promise<AuthPayload | "rejected"> => {
    const r = await this.raw({ method: "POST", path: "/auth/refresh", body: { refreshToken } });
    if (r.status === 200 && r.body?.success && r.body.data) return r.body.data as AuthPayload;
    if (r.status === 401 || r.status === 403 || r.status === 400 || r.status === 422) return "rejected";
    throw new Error(`Làm mới phiên thất bại (${r.status})`);
  };

  private revokeFn = async (refreshToken: string) => {
    await this.raw({ method: "POST", path: "/auth/logout", body: { refreshToken } });
  };

  /**
   * Đăng nhập. [clientIp] (IP thật của người dùng, chỉ khi TRUST_PROXY) được chuyển cho API qua X-Forwarded-For để giới hạn đăng nhập
   * sai của API tính theo người dùng thay vì theo máy chủ web — API chỉ tin header này từ proxy khai báo (loopback mặc định).
   */
  async login(login: string, password: string, clientIp?: string): Promise<{ session: WebSession } | { result: UpstreamResult }> {
    const ip = clientIp && clientIp !== "direct" && clientIp !== "unknown" && /^[0-9a-fA-F:.]{2,45}$/.test(clientIp) ? clientIp : undefined;
    const r = await this.raw({ method: "POST", path: "/auth/login", body: { login, password }, headers: ip ? { "X-Forwarded-For": ip } : undefined });
    if (r.status !== 200 || !r.body?.success || !r.body.data) return { result: r };
    return { session: this.store.create(r.body.data as AuthPayload) };
  }

  /** Đăng xuất: luôn huỷ phiên cục bộ (kể cả khi API lỗi); refresh đang chạy không phục hồi được phiên này. */
  async logout(s: WebSession) {
    this.store.destroy(s.id);
    const pending = s.refreshing;
    if (pending) await pending.catch(() => false); // refresh xong sẽ tự thu hồi token mới (s.destroyed)
    await this.revokeFn(s.refresh).catch(() => undefined);
  }

  async call(s: WebSession, req: Omit<UpstreamRequest, "token">): Promise<CallResult> {
    if (s.destroyed) return { expired: true };
    // Sắp hết hạn → làm mới trước (dùng chung promise với yêu cầu khác)
    if (s.accessExp - this.now() < 20_000) {
      const ok = await this.store.ensureFresh(s, s.gen, this.refreshFn, this.revokeFn);
      if (!ok) return { expired: true };
    }
    const gen = s.gen;
    let r = await this.raw({ ...req, token: s.access });
    if (r.status === 401 && r.authChallenge) {
      const ok = await this.store.ensureFresh(s, gen, this.refreshFn, this.revokeFn);
      if (!ok) return { expired: true };
      r = await this.raw({ ...req, token: s.access });
      if (r.status === 401 && r.authChallenge) {
        this.store.destroy(s.id);
        return { expired: true };
      }
    }
    if (r.status === 403) s.perms = undefined; // quyền có thể vừa đổi → lần sau tải lại
    return r;
  }

  /** Quyền của phiên (cache 60 giây trong phiên; 403 hoặc force → tải lại). */
  async permissions(s: WebSession, force = false): Promise<MyPermissions | null> {
    if (!force && s.perms && this.now() - s.perms.at < 60_000) return s.perms.value;
    const r = await this.call(s, { method: "GET", path: "/me/permissions" });
    if ("expired" in r || r.status !== 200 || !r.body?.data) return null;
    const value = r.body.data as MyPermissions;
    if (!s.destroyed) s.perms = { value, at: this.now() };
    return value;
  }
}
