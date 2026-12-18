import "server-only";
import { serverConfig } from "./lintin/config";
import { Gateway } from "./lintin/gateway";
import { SessionStore } from "./session/store";
import { RateLimiter } from "./security";

// Một bản duy nhất cho tiến trình (globalThis giữ qua hot reload khi dev).
const g = globalThis as unknown as { __lintin?: { gateway: Gateway; loginLimiter: RateLimiter; sweep?: ReturnType<typeof setInterval> } };

export function runtime() {
  if (!g.__lintin) {
    const cfg = serverConfig();
    const store = new SessionStore({ max: cfg.sessionMax, idleMs: cfg.sessionIdleMs });
    const gateway = new Gateway(store, { base: () => serverConfig().apiBase, timeoutMs: () => serverConfig().timeoutMs });
    const loginLimiter = new RateLimiter(cfg.loginLimit, cfg.loginWindowMs);
    const sweep = setInterval(() => {
      store.sweep();
      loginLimiter.sweep();
    }, 60_000);
    sweep.unref?.();
    g.__lintin = { gateway, loginLimiter, sweep };
  }
  return g.__lintin;
}
