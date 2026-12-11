using LHT.Application.Features.ExchangeRates;

namespace LHT.Api.Services;

/// <summary>
/// Tỷ giá quy ra VND cho job tỷ giá HẠCH TOÁN (dùng chung lần lấy với tiện ích Thị trường qua <see cref="FxFeedClient"/>):
/// 1. Vietcombank — giá CHUYỂN KHOẢN; thiếu thì trung bình mua/bán và GHI RÕ nguồn là trung bình;
/// 2. ExchangeRate-API (tham chiếu) cho mã Vietcombank không niêm yết.
/// Nguồn lỗi → dùng tạm bản cũ nhưng kèm thời điểm lấy (AsOf) để job KHÔNG ghi giá cũ thành tỷ giá hôm nay.
/// </summary>
public sealed class HttpMarketRateSource(FxFeedClient feed, ILogger<HttpMarketRateSource> logger) : IMarketRateSource
{
    public async Task<IReadOnlyDictionary<string, VndQuote>> GetVndQuotesAsync(IReadOnlyCollection<string> codes, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        var result = new Dictionary<string, VndQuote>(StringComparer.OrdinalIgnoreCase);
        var vcb = await TryAsync(() => feed.GetVcbAsync(ct), () => FxFeedClient.LastVcb, "Vietcombank", ct);
        if (vcb is not null)
            foreach (var r in vcb.Rows.Where(r => codes.Contains(r.Code, StringComparer.OrdinalIgnoreCase)))
            {
                if (r.BuyTransfer is { } t) result[r.Code] = new(t, "Vietcombank", vcb.FetchedAt);
                else if (r.BuyCash is { } b && r.Sell is { } s) result[r.Code] = new((b + s) / 2, "Vietcombank (trung bình mua/bán)", vcb.FetchedAt);
                else if ((r.Sell ?? r.BuyCash) is { } one) result[r.Code] = new(one, r.Sell is not null ? "Vietcombank (giá bán)" : "Vietcombank (giá mua)", vcb.FetchedAt);
            }

        var rest = codes.Where(c => !result.ContainsKey(c)).ToList();
        if (rest.Count > 0)
        {
            var er = await TryAsync(() => feed.GetErAsync(ct), () => FxFeedClient.LastEr, "ExchangeRate-API", ct);
            if (er is not null)
                foreach (var c in rest)
                    if (er.VndPerUnit.TryGetValue(c, out var v)) result[c] = new(v, "ExchangeRate-API (tham chiếu)", er.FetchedAt);
        }
        return result;
    }

    private async Task<T?> TryAsync<T>(Func<Task<T>> fetch, Func<T?> last, string name, CancellationToken ct) where T : class
    {
        try
        {
            return await fetch();
        }
        // Chỉ để lọt lỗi huỷ khi CHÍNH máy chủ đang dừng. Nguồn treo → HttpClient.Timeout ném TaskCanceledException (cũng là
        // OperationCanceledException) — phải bắt ở đây, nếu không lỗi lan lên job nền và .NET dừng cả API.
        catch (Exception ex) when (!ct.IsCancellationRequested)
        {
            var code = ex switch
            {
                LHT.Application.Features.MarketPrices.MarketSourceException m => m.Code,
                OperationCanceledException => "TIMEOUT",
                _ => ex.GetType().Name,
            };
            logger.LogWarning("Không lấy được tỷ giá từ {Source}: {Error}", name, code);
            return last(); // bản cũ — job hạch toán tự loại nếu quá cũ
        }
    }
}
