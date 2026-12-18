import type { NextConfig } from "next";

// Trang chạy sau Cloudflare Tunnel → NGINX → Next (127.0.0.1:3100). Không ghi token / dữ liệu riêng vào HTML.
const securityHeaders = [
  { key: "X-Content-Type-Options", value: "nosniff" },
  { key: "Referrer-Policy", value: "same-origin" },
  { key: "X-Frame-Options", value: "DENY" },
  { key: "Permissions-Policy", value: "camera=(), microphone=(), geolocation=()" },
];

const nextConfig: NextConfig = {
  poweredByHeader: false,
  reactStrictMode: true,
  output: "standalone",
  async headers() {
    return [
      { source: "/:path*", headers: securityHeaders },
      // Dữ liệu riêng: không cache ở CDN / trình duyệt
      { source: "/bff/:path*", headers: [{ key: "Cache-Control", value: "no-store" }] },
      { source: "/(app|admin|login)(.*)", headers: [{ key: "Cache-Control", value: "no-store" }] },
    ];
  },
};

export default nextConfig;
