using LHT.Application.Abstractions;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;

namespace LHT.Application.Features.MarketPrices;

public sealed record MarketInstrumentDto(
    string Id,
    string Kind,
    string Code,
    string Name,
    string Aliases,
    string Source,
    string SourceName,
    string? Region,
    string Currency,
    string Unit,
    decimal UnitFactor,
    IReadOnlyList<string> Sides,
    bool IsReference,
    bool Active,
    string? NativeUnit = null,
    bool Manual = false);

public sealed record MarketGroupDto(
    string Kind,
    bool Enabled,
    bool Available,
    string? Note,
    string? OfficialUrl,
    string PreferredSide,
    string? DisplayUnit,
    IReadOnlyList<MarketInstrumentDto> Instruments,
    IReadOnlyList<string> Missing,
    bool Auto = false);

public sealed record MarketSourceDto(string Key, string Name, string? Url, string? Attribution, bool IsReference);

public sealed record MarketHomeBlockDto(string Kind, bool Enabled, int Limit);

public sealed record MarketConfigDto(
    string Version,
    bool Enabled,
    string BaseCode,
    IReadOnlyList<MarketGroupDto> Groups,
    IReadOnlyList<MarketSourceDto> Sources,
    IReadOnlyList<MarketHomeBlockDto> Home,
    IReadOnlyList<string>? Capabilities = null,
    int IntervalMinutes = 30,
    int ManualCooldownMinutes = 5);

public sealed record MarketQuoteDto(
    string InstrumentId,
    string Side,
    decimal Value,
    string Currency,
    string Unit,
    DateTimeOffset? PublishedAt,
    DateTimeOffset? EffectiveAt,
    DateTimeOffset ObservedAt,
    DateTimeOffset? FetchedAt,
    string Source,
    string Freshness,
    decimal? PreviousValue,
    DateTimeOffset? PreviousAt,
    bool Cross);

public sealed record MarketSourceStatusDto(
    string Source,
    string Status,
    string Freshness,
    DateTimeOffset? LastAttemptAt,
    DateTimeOffset? LastSuccessAt,
    DateTimeOffset? LastPublishedAt,
    string? ErrorCode,
    DateTimeOffset? NextAttemptAt);

public sealed record MarketLatestDto(
    string Version,
    string BaseCode,
    IReadOnlyList<MarketQuoteDto> Quotes,
    IReadOnlyList<string> Missing,
    IReadOnlyList<MarketSourceStatusDto> Sources,
    IReadOnlyList<MarketQuoteDto>? Upcoming = null);

public sealed record MarketPointDto(DateTimeOffset At, decimal Value, bool Baseline);

public sealed record MarketHistoryDto(
    string InstrumentId,
    string Side,
    string Currency,
    string Unit,
    string Source,
    DateTimeOffset From,
    DateTimeOffset To,
    IReadOnlyList<MarketPointDto> Points,
    bool Downsampled,
    decimal? Min = null,
    decimal? Max = null,
    int RealPoints = 0);

/// <summary>
/// Đọc dữ liệu thị trường cho app — chỉ trong phạm vi máy chủ công bố (mã ngoài danh sách bị từ chối, không mở rộng theo tham số).
/// Kết quả được đệm ngắn trong bộ nhớ và làm mới ngay khi có giá mới, nên kéo làm mới liên tục không đè CSDL hay gọi nguồn.
/// </summary>
public sealed class MarketQueryService(
    IAppDbContext db,
    MarketConfig config,
    IEnumerable<IMarketQuoteProvider> providers,
    TimeProvider clock,
    IMemoryCache cache)
{
    private static readonly TimeSpan CacheFor = TimeSpan.FromSeconds(60);
    public static readonly int[] HistoryDays = [7, 30, 90, 365];
    private const int MaxPoints = 1500;

    private Dictionary<string, IMarketQuoteProvider> Providers => providers.ToDictionary(p => p.SourceKey, StringComparer.OrdinalIgnoreCase);

    private string CacheKey(string what) => $"market:{config.Version}:{MarketRefreshService.DataVersion}:{what}";

    private static int StaleMinutes(MarketPricesOptions o, string kind)
        => kind switch { MarketKinds.Gold => o.Gold.StaleAfterMinutes, MarketKinds.Fuel => o.Fuel.StaleAfterMinutes, _ => o.Fx.StaleAfterMinutes };

    public Task<MarketConfigDto> GetConfigAsync(CancellationToken ct)
        => cache.GetOrCreateAsync(CacheKey("config"), e => { e.AbsoluteExpirationRelativeToNow = CacheFor; return BuildConfigAsync(ct); })!;

    private async Task<MarketConfigDto> BuildConfigAsync(CancellationToken ct)
    {
        var o = config.Current;
        var prov = Providers;
        var groups = new List<MarketGroupDto>();
        var instruments = o.Enabled ? await db.Set<MarketInstrument>().AsNoTracking().ToListAsync(ct) : [];
        var statuses = o.Enabled ? await db.Set<MarketSourceStatus>().AsNoTracking().ToListAsync(ct) : [];

        MarketInstrumentDto Dto(MarketInstrument i)
        {
            prov.TryGetValue(i.SourceKey, out var p);
            return new(i.Key, i.Kind, i.ProductCode, i.Name, CurrencyNames.AliasesOf(i.ProductCode), i.SourceKey, p?.DisplayName ?? i.SourceKey,
                i.RegionCode, i.QuoteCurrency, i.Unit, i.UnitFactor, p?.Sides ?? [], p?.IsReference ?? false, i.IsActive);
        }

        // Ngoại tệ: đúng thứ tự Codes; mỗi mã lấy từ nguồn đầu tiên trong Sources có niêm yết
        {
            var fx = o.Fx;
            var list = new List<MarketInstrumentDto>();
            var missing = new List<string>();
            if (o.Enabled && fx.Enabled)
                foreach (var code in fx.Codes)
                {
                    var inst = fx.Sources
                        .Where(prov.ContainsKey)
                        .Select(s => instruments.FirstOrDefault(i => i.Kind == MarketKinds.Fx && i.SourceKey == s && i.ProductCode == code && i.IsActive))
                        .FirstOrDefault(i => i is not null);
                    if (inst is null) missing.Add(code); else list.Add(Dto(inst));
                }
            var available = list.Count > 0;
            groups.Add(new(MarketKinds.Fx, o.Enabled && fx.Enabled, available,
                !fx.Enabled ? "Máy chủ chưa bật nhóm tỷ giá" : available ? null : "Chưa có dữ liệu tỷ giá từ nguồn",
                null, fx.PreferredSide, null, list, missing));
        }

        foreach (var (kind, g) in new[] { (MarketKinds.Gold, o.Gold), (MarketKinds.Fuel, o.Fuel) })
        {
            var sources = g.Sources.Where(prov.ContainsKey).ToList();
            var manual = sources.Where(s => prov[s].IsManual).ToHashSet();
            // Nguồn có danh mục Products (nhập tay hoặc tự động ghép theo danh mục): đúng thứ tự Products, tên/đơn vị/loại giá theo cấu hình
            var catalogSources = sources.Where(s => manual.Contains(s) || g.Products.Any(pr => pr.Source == s)).ToHashSet();
            var catalogList = new List<MarketInstrumentDto>();
            var catalogMissing = new List<string>();
            if (o.Enabled && g.Enabled)
                foreach (var pr in g.Products.Where(pr => catalogSources.Contains(pr.Source)))
                    foreach (var region in pr.Regions.Count == 0 ? [null] : pr.Regions.Select(x => (string?)x))
                    {
                        var key = MarketRefreshService.KeyOf(kind, pr.Source, pr.Code, region);
                        var inst = instruments.FirstOrDefault(i => i.Key == key && i.Unit == pr.Unit);
                        if (inst is null) { catalogMissing.Add(region is null ? pr.Name : $"{pr.Name} (vùng {region})"); continue; }
                        var p = prov[pr.Source];
                        var unit = kind == MarketKinds.Gold && ManualMarketSources.GoldUnitsAllowed.Contains(g.DisplayUnit) ? g.DisplayUnit : pr.Unit;
                        catalogList.Add(new(key, kind, pr.Code, pr.Name, "", pr.Source, p.DisplayName, region, inst.QuoteCurrency, unit, 1,
                            pr.Sides, false, pr.Active, pr.Unit, p.IsManual));
                    }
            var auto = sources.Where(s => !catalogSources.Contains(s)).ToList();
            var list = !(o.Enabled && g.Enabled) ? catalogList : catalogList.Concat(instruments
                .Where(i => i.Kind == kind && auto.Contains(i.SourceKey) && (g.ProductKeys.Count == 0 || g.ProductKeys.Contains(i.ProductCode))
                    && (g.Regions.Count == 0 || i.RegionCode is null || g.Regions.Contains(i.RegionCode)))
                .OrderBy(i => g.ProductKeys.IndexOf(i.ProductCode) is var x && x < 0 ? int.MaxValue : x)
                .ThenBy(i => i.RegionCode).ThenBy(i => i.Name)
                .Select(Dto)).ToList();
            var autoSources = sources.Where(s => !prov[s].IsManual).ToList();
            string? note = !g.Enabled ? "Chưa có nguồn dữ liệu được duyệt quyền sử dụng"
                : sources.Count == 0 ? $"Nguồn dữ liệu chưa được tích hợp (cấu hình {(kind == MarketKinds.Gold ? "Gold" : "Fuel")}.Sources trên máy chủ)"
                : list.Count == 0 ? (autoSources.Count == 0 ? "Quản trị viên chưa nhập bảng giá" : AutoNote(autoSources)) : null;
            groups.Add(new(kind, o.Enabled && g.Enabled, list.Count > 0, note, g.OfficialUrl, g.PreferredSide, g.DisplayUnit, list, catalogMissing, autoSources.Count > 0));
        }

        // Nhóm tự động chưa có giá → nói rõ vì sao (mã lỗi nguồn / đang chờ lần lấy đầu) để người dùng tự kiểm tra
        string AutoNote(List<string> keys)
        {
            var parts = keys.Select(k =>
            {
                var st = statuses.FirstOrDefault(x => x.SourceKey == k);
                var name = prov[k].DisplayName;
                return st is null || st.LastAttemptAt is null ? $"{name}: máy chủ chưa lấy lần nào (job chạy sau khi khởi động ~1 phút)"
                    : st.Status == "error" ? $"{name}: lỗi {st.ErrorCode}{(st.RetryAfter is { } ra ? $", tự thử lại lúc {ra.ToOffset(TimeSpan.FromHours(7)):HH:mm}" : "")}"
                    : $"{name}: lấy được nhưng không khớp sản phẩm nào trong danh mục (kiểm tra Match / RegionNames)";
            });
            return "Chưa có giá. " + string.Join("; ", parts);
        }

        var used = groups.SelectMany(g => g.Instruments).Select(i => i.Source).Distinct();
        var srcs = used.Where(prov.ContainsKey).Select(k => prov[k]).Select(p => new MarketSourceDto(p.SourceKey, p.DisplayName, p.SourceUrl, p.Attribution, p.IsReference)).ToList();
        var h = o.Home;
        var home = h.Order.Select(k => k switch
        {
            MarketKinds.Fx => new MarketHomeBlockDto(k, h.FxEnabled && o.Enabled && o.Fx.Enabled, h.FxLimit),
            MarketKinds.Gold => new MarketHomeBlockDto(k, h.GoldEnabled && o.Enabled && o.Gold.Enabled, h.GoldLimit),
            _ => new MarketHomeBlockDto(k, h.FuelEnabled && o.Enabled && o.Fuel.Enabled, h.FuelLimit),
        }).ToList();
        // Phiên bản đổi khi cấu hình HOẶC danh mục mã đổi → app biết làm mới danh sách
        var catalogSig = string.Join(',', groups.SelectMany(g => g.Instruments.Select(i => i.Id)));
        var version = $"{config.Version}-{(uint)catalogSig.GetHashCode():x8}";
        var caps = new List<string>();
        if (o.Enabled && o.Gold.Enabled && o.Gold.ValuationEnabled) caps.Add("goldValuation");
        return new(version, o.Enabled, o.Fx.BaseCode, groups, srcs, home, caps, o.IntervalMinutes, o.ManualCooldownMinutes);
    }

    public async Task<MarketLatestDto> GetLatestAsync(string? kind, IReadOnlyCollection<string>? ids, CancellationToken ct)
    {
        var cfg = await GetConfigAsync(ct);
        var published = cfg.Groups.Where(g => kind is null || g.Kind == kind).SelectMany(g => g.Instruments).ToList();
        var wanted = ids is { Count: > 0 } ? ids.Take(100).ToList() : published.Select(i => i.Id).ToList();
        var key = CacheKey($"latest:{string.Join(',', wanted.Order())}");
        return (await cache.GetOrCreateAsync(key, e =>
        {
            e.AbsoluteExpirationRelativeToNow = CacheFor;
            return BuildLatestAsync(cfg, published, wanted, ct);
        }))!;
    }

    private async Task<MarketLatestDto> BuildLatestAsync(MarketConfigDto cfg, List<MarketInstrumentDto> published, List<string> wanted, CancellationToken ct)
    {
        var o = config.Current;
        var now = clock.GetUtcNow();
        var pub = published.ToDictionary(i => i.Id);
        var missing = wanted.Where(w => !pub.ContainsKey(w)).ToList(); // ngoài phạm vi công bố → không trả
        var keys = wanted.Where(pub.ContainsKey).ToList();
        // Đồng đối chiếu khác VND → cần thêm giá của đồng đó ở cùng nguồn để tính chéo
        var baseCode = cfg.BaseCode;
        var cross = baseCode != "VND";
        var lookupKeys = keys.ToList();
        if (cross)
            foreach (var src in keys.Where(k => pub[k].Kind == MarketKinds.Fx).Select(k => pub[k].Source).Distinct())
                lookupKeys.Add(MarketRefreshService.KeyOf(MarketKinds.Fx, src, baseCode, null));

        var insts = await db.Set<MarketInstrument>().AsNoTracking().Where(i => lookupKeys.Contains(i.Key)).ToListAsync(ct);
        var idOf = insts.ToDictionary(i => i.Key, i => i.Id);
        var instIds = insts.Select(i => i.Id).ToList();
        // 2 điểm mới nhất của từng chuỗi: hiện tại + kỳ trước (cùng nguồn, cùng mã, cùng loại giá)
        // Giá đã có hiệu lực (giá công bố cho tương lai không thay giá hiện hành)
        var current = db.Set<MarketQuote>().AsNoTracking().Where(q => q.EffectiveAt == null || q.EffectiveAt <= now);
        var newest = await current
            .Where(q => instIds.Contains(q.InstrumentId))
            .GroupBy(q => new { q.InstrumentId, q.Side })
            .Select(g => g.OrderByDescending(q => q.ObservedAt).First())
            .ToListAsync(ct);
        var newestIds = newest.Select(q => q.Id).ToList();
        var older = await current
            .Where(q => instIds.Contains(q.InstrumentId) && !newestIds.Contains(q.Id))
            .GroupBy(q => new { q.InstrumentId, q.Side })
            .Select(g => g.OrderByDescending(q => q.ObservedAt).First())
            .ToListAsync(ct);
        var rows = newest.Concat(older).ToList();
        var future = await db.Set<MarketQuote>().AsNoTracking()
            .Where(q => instIds.Contains(q.InstrumentId) && q.EffectiveAt > now)
            .ToListAsync(ct);
        // Mỗi chuỗi một giá sắp áp dụng: bản nhập sau cùng (sửa lại thì bản mới thay bản cũ)
        var upcomingOf = future.GroupBy(q => (q.InstrumentId, q.Side)).ToDictionary(g => g.Key, g => g.OrderByDescending(q => q.ObservedAt).First());
        var upcoming = new List<MarketQuoteDto>();
        var series = rows.GroupBy(q => (q.InstrumentId, q.Side)).ToDictionary(g => g.Key, g => g.OrderByDescending(q => q.ObservedAt).ToList());

        var statuses = await GetStatusAsync(ct);
        var statusOf = statuses.ToDictionary(s => s.Source);
        var quotes = new List<MarketQuoteDto>();
        foreach (var k in keys)
        {
            var meta = pub[k];
            if (!idOf.TryGetValue(k, out var iid)) { missing.Add(k); continue; }
            statusOf.TryGetValue(meta.Source, out var st);
            var fresh = st?.Freshness ?? "stale";
            if (cross && meta.Kind == MarketKinds.Fx)
            {
                // Tỷ giá chéo A/B = (VND/A) ÷ (VND/B), cùng nguồn, cùng loại giá giữa (chuyển khoản / tham chiếu) — không tính chéo giá mua/bán
                var side = meta.IsReference ? MarketSides.Reference : MarketSides.BuyTransfer;
                var baseKey = MarketRefreshService.KeyOf(MarketKinds.Fx, meta.Source, baseCode, null);
                if (!idOf.TryGetValue(baseKey, out var bid) || !series.TryGetValue((iid, side), out var a) || !series.TryGetValue((bid, side), out var b))
                {
                    missing.Add(k);
                    continue;
                }
                var cur = a[0].Value / b[0].Value;
                // Kỳ trước chỉ tính khi cả hai đồng có điểm trước đó
                decimal? prev = a.Count > 1 && b.Count > 0 ? a[1].Value / (b.Count > 1 && b[1].ObservedAt >= a[1].ObservedAt ? b[1].Value : b[0].Value) : null;
                var at = a[0].ObservedAt > b[0].ObservedAt ? a[0] : b[0];
                quotes.Add(new(k, MarketSides.Reference, Math.Round(cur, 10), baseCode, meta.Unit, at.PublishedAt, at.EffectiveAt, at.ObservedAt,
                    st?.LastSuccessAt, meta.Source, fresh, prev is null ? null : Math.Round(prev.Value, 10), a.Count > 1 ? a[1].ObservedAt : null, true));
                continue;
            }
            var any = false;
            var factor = DisplayFactor(meta);
            foreach (var side in meta.Sides.Count > 0 ? meta.Sides : MarketSides.All.ToList())
            {
                if (upcomingOf.TryGetValue((iid, side), out var up))
                {
                    upcoming.Add(Q(k, meta, up, null, st, fresh, factor));
                    any = true;
                }
                if (!series.TryGetValue((iid, side), out var s)) continue;
                any = true;
                quotes.Add(Q(k, meta, s[0], s.Count > 1 ? s[1] : null, st, fresh, factor));
            }
            if (!any) missing.Add(k);
        }
        return new(cfg.Version, baseCode, quotes, missing, statuses, upcoming);
    }

    /// <summary>Hệ số đổi giá lưu (theo đơn vị niêm yết) sang đơn vị hiển thị của nhóm — chỉ vàng (lượng / chỉ / gam). Không làm tròn.</summary>
    public static decimal DisplayFactor(MarketInstrumentDto meta)
        => meta.NativeUnit is { } n && n != meta.Unit && meta.Kind == MarketKinds.Gold ? GoldUnits.GramsOf(meta.Unit) / GoldUnits.GramsOf(n) : 1m;

    private static MarketQuoteDto Q(string key, MarketInstrumentDto meta, MarketQuote cur, MarketQuote? prev, MarketSourceStatusDto? st, string fresh, decimal factor = 1)
        => new(key, cur.Side, cur.Value * factor, meta.Currency, meta.Unit, cur.PublishedAt, cur.EffectiveAt, cur.ObservedAt, st?.LastSuccessAt, meta.Source, fresh,
            prev is null ? null : prev.Value * factor, prev is null ? null : prev.EffectiveAt ?? prev.PublishedAt ?? prev.ObservedAt, false);

    public async Task<List<MarketSourceStatusDto>> GetStatusAsync(CancellationToken ct)
    {
        var o = config.Current;
        var now = clock.GetUtcNow();
        var prov = Providers;
        var enabled = MarketRefreshService.EnabledSources(o).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var rows = await db.Set<MarketSourceStatus>().AsNoTracking().ToListAsync(ct);
        return rows.Where(r => enabled.Contains(r.SourceKey)).Select(r =>
        {
            var kind = prov.TryGetValue(r.SourceKey, out var p) ? p.Kind : MarketKinds.Fx;
            var stale = r.LastSuccessAt is null || now - r.LastSuccessAt.Value > TimeSpan.FromMinutes(StaleMinutes(o, kind));
            return new MarketSourceStatusDto(r.SourceKey, r.Status, stale ? "stale" : "fresh", r.LastAttemptAt, r.LastSuccessAt, r.LastPublishedAt, r.ErrorCode, r.RetryAfter);
        }).ToList();
    }

    /// <summary>Lịch sử điểm thật trong khoảng; kèm 1 điểm ngay trước khoảng (Baseline) để biết giá đầu kỳ. Không nội suy.</summary>
    public async Task<MarketHistoryDto?> GetHistoryAsync(string id, string? side, int days, CancellationToken ct)
    {
        var cfg = await GetConfigAsync(ct);
        var meta = cfg.Groups.SelectMany(g => g.Instruments).FirstOrDefault(i => i.Id == id);
        if (meta is null) return null; // ngoài phạm vi công bố
        var o = config.Current;
        days = HistoryDays.Contains(days) ? days : 30;
        days = Math.Min(days, o.RetentionDays);
        side ??= meta.Sides.Contains(cfg.Groups.First(g => g.Kind == meta.Kind).PreferredSide) ? cfg.Groups.First(g => g.Kind == meta.Kind).PreferredSide : meta.Sides.FirstOrDefault() ?? MarketSides.Reference;
        if (!meta.Sides.Contains(side)) return null;

        var key = CacheKey($"history:{id}:{side}:{days}");
        return await cache.GetOrCreateAsync(key, async e =>
        {
            e.AbsoluteExpirationRelativeToNow = CacheFor;
            var to = clock.GetUtcNow();
            var from = to.AddDays(-days);
            var iid = await db.Set<MarketInstrument>().AsNoTracking().Where(i => i.Key == id).Select(i => (Guid?)i.Id).FirstOrDefaultAsync(ct);
            if (iid is null) return new MarketHistoryDto(id, side, meta.Currency, meta.Unit, meta.Source, from, to, [], false);
            // Mốc nghiệp vụ thống nhất cho LỌC, SẮP XẾP và HIỂN THỊ: giờ áp dụng → (nhập tay) giờ công bố → giờ máy chủ ghi nhận.
            // Chỉ điểm đã có hiệu lực (giá sắp áp dụng không vào lịch sử hiện hành).
            var factor = DisplayFactor(meta);
            var q = db.Set<MarketQuote>().AsNoTracking().Where(x => x.InstrumentId == iid && x.Side == side && (x.EffectiveAt == null || x.EffectiveAt <= to));
            var rows = meta.Manual
                ? q.Select(x => new { At = x.EffectiveAt ?? x.PublishedAt ?? x.ObservedAt, x.ObservedAt, x.Value })
                : q.Select(x => new { At = x.EffectiveAt ?? x.ObservedAt, x.ObservedAt, x.Value });
            var raw = await rows.Where(x => x.At >= from && x.At <= to).OrderBy(x => x.At).ThenBy(x => x.ObservedAt).ToListAsync(ct);
            var before = await rows.Where(x => x.At < from).OrderByDescending(x => x.At).ThenByDescending(x => x.ObservedAt).FirstOrDefaultAsync(ct);
            // Nhiều bản ghi cùng mốc (nhập sửa lại) → bản ghi nhận sau cùng là bản có hiệu lực; không tự chọn giá cao/thấp
            var list = raw.GroupBy(x => x.At).Select(g => g.Last()).Select(p => new MarketPointDto(p.At, p.Value * factor, false)).ToList();
            decimal? min = list.Count > 0 ? list.Min(p => p.Value) : null, max = list.Count > 0 ? list.Max(p => p.Value) : null; // trên toàn bộ điểm thật, trước khi rút gọn
            var real = list.Count;
            var down = false;
            if (list.Count > MaxPoints)
            {
                // Giữ điểm thật cuối mỗi ngày (giờ VN), không tạo giá mới
                var vn = TimeSpan.FromHours(7);
                list = list.GroupBy(p => p.At.ToOffset(vn).Date).Select(g => g.Last()).ToList();
                down = true;
            }
            if (before is not null) list.Insert(0, new MarketPointDto(before.At, before.Value * factor, true));
            return new MarketHistoryDto(id, side, meta.Currency, meta.Unit, meta.Source, from, to, list, down, min, max, real);
        });
    }
}
