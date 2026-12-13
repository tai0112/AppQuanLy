using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using static LHT.Application.Features.Grocery.GroceryConst;

namespace LHT.Application.Features.Grocery;

public sealed class CsvImportRequest
{
    public string Csv { get; set; } = "";
    public bool Confirm { get; set; }
}

public sealed record CsvRowResult(int Line, string Status, IReadOnlyDictionary<string, string> Errors, string? Source, string? Store, string? Sku, string? Name,
    decimal? PackQuantity, string? Unit, long? PriceVnd, DateTimeOffset? ObservedAt, string? Availability, string? ProductKey, string? Action);

public sealed record CsvImportResult(bool Confirmed, int Total, int Valid, int Invalid, int Created, int Changed, int Confirmed2, int Pending, IReadOnlyList<CsvRowResult> Rows);

/// <summary>
/// Nhập giá CSV UTF-8 (có dòng tiêu đề): source, store, channel, sku, name, packQuantity, unit, priceVnd, observedAt, availability
/// (+ tuỳ chọn storeName, region, product). Xem trước trước, xác nhận mới ghi; còn dòng lỗi thì không ghi gì.
/// Chỉ nhập vào nguồn NHẬP TAY (csv-manual) — tách khỏi dữ liệu thu thập tự động. Không nhận giá âm / 0, thời gian tương lai, thiếu đơn vị.
/// </summary>
public sealed class GroceryCsvImportService(IAppDbContext db, GroceryIngestService ingest, TimeProvider clock)
{
    public const int MaxRows = 2000;
    public const int MaxBytes = 1_000_000;
    private static readonly string[] Required = ["source", "store", "channel", "sku", "name", "packquantity", "unit", "pricevnd", "observedat", "availability"];

    public async Task<CsvImportResult> ImportAsync(CsvImportRequest req, CancellationToken ct)
    {
        if (Encoding.UTF8.GetByteCount(req.Csv ?? "") > MaxBytes) throw new AppException(ErrorCodes.Validation, "Tệp CSV tối đa 1 MB");
        var lines = ParseCsv(req.Csv ?? "");
        if (lines.Count < 2) throw new AppException(ErrorCodes.Validation, "CSV cần dòng tiêu đề và ít nhất 1 dòng dữ liệu");
        if (lines.Count - 1 > MaxRows) throw new AppException(ErrorCodes.Validation, $"Tối đa {MaxRows} dòng mỗi lần");
        var header = lines[0].Select(h => h.Trim().ToLowerInvariant().TrimStart('﻿')).ToList();
        var missing = Required.Where(r => !header.Contains(r)).ToList();
        if (missing.Count > 0) throw new AppException(ErrorCodes.Validation, "Thiếu cột: " + string.Join(", ", missing));
        string? Col(List<string> row, string name) { var i = header.IndexOf(name); return i >= 0 && i < row.Count ? NullIfEmpty(row[i]) : null; }

        var sources = await db.Set<GrocerySource>().AsNoTracking().ToListAsync(ct);
        var products = await db.Set<GroceryProduct>().AsNoTracking().ToListAsync(ct);
        var now = clock.GetUtcNow();
        var rows = new List<(CsvRowResult R, ParsedListing? L, GrocerySource? S, StoreScopeDoc? St)>();
        var seen = new HashSet<string>();
        for (var n = 1; n < lines.Count; n++)
        {
            var row = lines[n];
            if (row.All(string.IsNullOrWhiteSpace)) continue;
            var e = new Dictionary<string, string>();
            var srcKey = Col(row, "source")?.ToLowerInvariant();
            var src = sources.FirstOrDefault(s => s.Key == srcKey);
            if (src is null) e["source"] = "Nguồn không tồn tại";
            else if (src.AdapterKey != "csv-manual") e["source"] = "Nguồn thu thập tự động — chỉ nhập CSV vào nguồn nhập tay";
            var store = Col(row, "store")?.ToLowerInvariant();
            if (store is null || !System.Text.RegularExpressions.Regex.IsMatch(store, "^[a-z0-9][a-z0-9._-]{0,59}$")) e["store"] = "Mã cửa hàng: chữ thường, số, . _ -";
            var channel = Col(row, "channel")?.ToLowerInvariant();
            if (channel is not ("online" or "instore")) e["channel"] = "online hoặc instore";
            var sku = Col(row, "sku");
            if (sku is null || sku.Length > 60) e["sku"] = "Bắt buộc, ≤ 60 ký tự";
            var name = Col(row, "name");
            if (name is null || name.Length > 300) e["name"] = "Bắt buộc, ≤ 300 ký tự";
            var qtyText = Col(row, "packquantity");
            decimal? qty = decimal.TryParse(qtyText?.Replace(',', '.'), NumberStyles.Number, CultureInfo.InvariantCulture, out var q) && q > 0 && q <= 1_000_000 ? q : null;
            if (qty is null) e["packQuantity"] = "Số > 0";
            var unit = Col(row, "unit")?.ToLowerInvariant();
            (decimal mul, string? u) = unit switch { "kg" => (1000m, Units.Gram), "g" or "gram" => (1m, Units.Gram), "l" or "lit" => (1000m, Units.Ml), "ml" => (1m, Units.Ml),
                "piece" or "qua" or "quả" or "cai" or "cái" => (1m, Units.Piece), "bunch" or "bo" or "bó" => (1m, Units.Bunch), _ => (0m, null) };
            if (u is null) e["unit"] = "Đơn vị: g, kg, ml, l, piece, bunch";
            var price = GroceryText.ParseVnd(Col(row, "pricevnd"));
            if (price is null) e["priceVnd"] = "Giá VND > 0, không âm, không phần lẻ";
            var obs = ParseTime(Col(row, "observedat"));
            if (obs is null) e["observedAt"] = "Thời điểm ISO 8601 (vd 2026-12-13T08:00:00+07:00)";
            else if (obs > now.AddMinutes(5)) e["observedAt"] = "Không được ở tương lai";
            var avail = (Col(row, "availability") ?? "unknown").ToLowerInvariant();
            if (avail is not (Avail.InStock or Avail.OutOfStock or Avail.Unknown)) e["availability"] = "in_stock, out_of_stock hoặc unknown";
            var productKey = Col(row, "product");
            if (productKey is not null && products.All(p => p.Key != productKey)) e["product"] = "Nguyên liệu không tồn tại";
            if (!seen.Add($"{srcKey}|{store}|{channel}|{sku}")) e["sku"] = "Trùng dòng khác (nguồn + cửa hàng + kênh + SKU)";

            ParsedListing? listing = null;
            StoreScopeDoc? scope = null;
            decimal? normQty = qty is { } qq && u is not null ? qq * mul : null;
            if (e.Count == 0)
            {
                var pack = u switch
                {
                    Units.Piece => new PackInfo(normQty, null, null, 1, false, false),
                    Units.Gram => new PackInfo(null, normQty, null, 1, false, false),
                    Units.Ml => new PackInfo(null, null, normQty, 1, false, false),
                    _ => new PackInfo(null, null, null, (int)Math.Max(1, normQty!.Value), false, true),
                };
                listing = new ParsedListing(sku!, "", name!, null, null, price!.Value, null, avail, pack, productKey, store, "csv");
                scope = new StoreScopeDoc { Code = store!, Name = Col(row, "storename") ?? store!, Region = Col(row, "region") ?? "VN", Channel = channel!, BranchVerified = true };
            }
            rows.Add((new CsvRowResult(n + 1, e.Count == 0 ? "ok" : "error", e, srcKey, store, sku, name, normQty, u, price, obs, avail, productKey, null), listing, src, scope));
        }

        var valid = rows.Count(r => r.R.Status == "ok");
        var invalid = rows.Count - valid;
        if (!req.Confirm || invalid > 0)
            return new CsvImportResult(false, rows.Count, valid, invalid, 0, 0, 0, 0, rows.Select(r => r.R).ToList());

        var runKey = "csv:" + Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(req.Csv!)))[..16];
        var results = new List<CsvRowResult>();
        foreach (var (r, l, s, sc) in rows)
        {
            var store = await db.Set<GroceryStore>().FirstOrDefaultAsync(x => x.SourceId == s!.Id && x.Code == sc!.Code, ct);
            if (store is null)
            {
                store = new GroceryStore { Id = Guid.CreateVersion7(), SourceId = s!.Id, Code = sc!.Code, Name = sc.Name, Region = sc.Region, Channel = sc.Channel, BranchVerified = true };
                db.Set<GroceryStore>().Add(store);
                await db.SaveChangesAsync(ct);
            }
            var outcome = await ingest.ApplyListingAsync(s!, store, l!, null, r.ObservedAt!.Value, null, null, runKey, false, "csv", now, ct);
            if (r.ProductKey is { } pk)
            {
                // Quản trị chỉ định nguyên liệu → ghép xác nhận (không đoán theo tên)
                var pid = products.First(p => p.Key == pk).Id;
                await db.Set<GroceryListing>().Where(x => x.SourceId == s.Id && x.SourceSku == l.Sku && x.Variant == "")
                    .ExecuteUpdateAsync(u => u.SetProperty(x => x.ProductId, pid).SetProperty(x => x.MatchStatus, "confirmed")
                        .SetProperty(x => x.PackQuantity, r.PackQuantity).SetProperty(x => x.PackUnit, r.Unit), ct);
            }
            results.Add(r with { Action = outcome.Action });
        }
        int N(string a) => results.Count(x => x.Action == a);
        return new CsvImportResult(true, rows.Count, valid, 0, N("created"), N("changed"), N("confirmed"), N("pending"), results);
    }

    private static string? NullIfEmpty(string s) => string.IsNullOrWhiteSpace(s) ? null : s.Trim();

    private static DateTimeOffset? ParseTime(string? s)
    {
        if (s is null) return null;
        if (DateTimeOffset.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.None, out var d) && (s.Contains('+') || s.EndsWith('Z') || s.LastIndexOf('-') > 9))
            return d.ToUniversalTime();
        // Không có múi giờ → hiểu là giờ Việt Nam
        return DateTime.TryParseExact(s, ["yyyy-MM-dd HH:mm", "yyyy-MM-ddTHH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-ddTHH:mm:ss"], CultureInfo.InvariantCulture, DateTimeStyles.None, out var l)
            ? new DateTimeOffset(l, VietnamOffset).ToUniversalTime() : null;
    }

    /// <summary>CSV theo RFC 4180: dấu phẩy, ngoặc kép, "" trong ngoặc, xuống dòng trong ngoặc.</summary>
    public static List<List<string>> ParseCsv(string text)
    {
        var rows = new List<List<string>>();
        var row = new List<string>();
        var cur = new StringBuilder();
        var quoted = false;
        for (var i = 0; i < text.Length; i++)
        {
            var c = text[i];
            if (quoted)
            {
                if (c == '"' && i + 1 < text.Length && text[i + 1] == '"') { cur.Append('"'); i++; }
                else if (c == '"') quoted = false;
                else cur.Append(c);
            }
            else if (c == '"') quoted = true;
            else if (c == ',') { row.Add(cur.ToString()); cur.Clear(); }
            else if (c == '\n' || c == '\r')
            {
                if (c == '\r' && i + 1 < text.Length && text[i + 1] == '\n') i++;
                row.Add(cur.ToString()); cur.Clear();
                rows.Add(row); row = [];
            }
            else cur.Append(c);
        }
        if (cur.Length > 0 || row.Count > 0) { row.Add(cur.ToString()); rows.Add(row); }
        return rows;
    }
}
