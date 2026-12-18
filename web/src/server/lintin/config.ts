import "server-only";

/** Cấu hình phía server (đọc từ biến môi trường mỗi lần gọi để test đổi được). Không bao giờ gửi ra trình duyệt. */
export function serverConfig() {
  const num = (v: string | undefined, d: number) => (v && Number.isFinite(Number(v)) ? Number(v) : d);
  return {
    apiBase: process.env.LINTIN_API_BASE_URL ?? "http://127.0.0.1:5000/api/v1",
    origins: (process.env.WEB_ORIGINS ?? "http://localhost:3100").split(",").map((s) => s.trim()).filter(Boolean),
    trustProxy: process.env.TRUST_PROXY === "1",
    sessionMax: num(process.env.SESSION_MAX, 5000),
    sessionIdleMs: num(process.env.SESSION_IDLE_MINUTES, 720) * 60_000,
    loginLimit: num(process.env.LOGIN_RATE_LIMIT, 10),
    loginWindowMs: num(process.env.LOGIN_RATE_WINDOW_MINUTES, 5) * 60_000,
    timeoutMs: num(process.env.UPSTREAM_TIMEOUT_MS, 15_000),
    // Mặc định Secure khi production; COOKIE_SECURE=0 chỉ dùng cho thử nghiệm nội bộ qua http (không dùng khi public)
    secureCookie: process.env.COOKIE_SECURE ? process.env.COOKIE_SECURE === "1" : process.env.NODE_ENV === "production",
  };
}
