using System.Net;
using Microsoft.AspNetCore.HttpOverrides;

namespace LHT.Api.Common;

/// <summary>
/// P1 — IP thật của client sau proxy. Chỉ tin X-Forwarded-For / X-Forwarded-Proto từ proxy KHAI BÁO (mặc định của ASP.NET: loopback
/// 127.0.0.0/8 + ::1, vd NGINX / Next.js BFF cùng máy). Thêm: "Network:TrustedProxies" (IP) và "Network:TrustedNetworks" (CIDR).
/// ForwardLimit = 1: chỉ lấy địa chỉ DO proxy gần nhất nối vào (client tự gửi X-Forwarded-For giả không có tác dụng).
/// Sau Cloudflare: NGINX phải đặt X-Forwarded-For = CF-Connecting-IP (real_ip) — nếu không, mọi người dùng mang IP biên của Cloudflare.
/// Người dùng đã đăng nhập KHÔNG bị giới hạn theo IP (khoá theo tài khoản); IP chỉ dùng cho API ẩn danh và nhật ký.
/// </summary>
public static class NetworkSetup
{
    public static void AddTrustedForwarding(IServiceCollection services, IConfiguration config)
    {
        services.Configure<ForwardedHeadersOptions>(o =>
        {
            o.ForwardedHeaders = ForwardedHeaders.XForwardedFor | ForwardedHeaders.XForwardedProto;
            o.ForwardLimit = 1;
            foreach (var ip in config.GetSection("Network:TrustedProxies").Get<string[]>() ?? [])
                if (IPAddress.TryParse(ip, out var addr)) o.KnownProxies.Add(addr);
            foreach (var cidr in config.GetSection("Network:TrustedNetworks").Get<string[]>() ?? [])
                if (System.Net.IPNetwork.TryParse(cidr, out var net)) o.KnownIPNetworks.Add(net);
        });
    }
}
