using System.Text.Json;
using LHT.Api.Controllers;
using LHT.Application.Common;
using LHT.Application.Features.Files.Uploads;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// P0.4: GET /api/v1/limits chỉ trả con số người dùng thấy, và mặc định trong mã khớp hợp đồng chung
/// docs/security/public-limits.json (Flutter và web cũng có test so với cùng tệp).
/// </summary>
public sealed class PublicLimitsTests
{
    private static readonly JsonSerializerOptions Web = new(JsonSerializerDefaults.Web);

    private static string ContractPath()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !File.Exists(Path.Combine(dir.FullName, "docs", "security", "public-limits.json"))) dir = dir.Parent;
        Assert.NotNull(dir);
        return Path.Combine(dir!.FullName, "docs", "security", "public-limits.json");
    }

    [Fact]
    public void Defaults_Match_Shared_Contract()
    {
        var json = JsonSerializer.SerializeToElement(LimitsController.Build(new ContentLimitOptions(), new UploadOptions()), Web);
        using var contract = JsonDocument.Parse(File.ReadAllText(ContractPath()));
        Assert.True(JsonElement.DeepEquals(contract.RootElement, json), $"Mặc định backend lệch hợp đồng: {json}");
    }

    [Fact]
    public void Payload_Exposes_Only_User_Facing_Numbers_And_Follows_Config()
    {
        var c = new ContentLimitOptions { PostMaxChars = 1234, SearchMaxChars = 77 };
        var u = new UploadOptions { MaxImageBytes = 3 * UploadOptions.MiB, DailyMaxImages = 9, TempRoot = "/secret/tmp" };
        var json = JsonSerializer.Serialize(LimitsController.Build(c, u), Web);
        Assert.Contains("\"maxChars\":1234", json);
        Assert.Contains("\"maxChars\":77", json);
        Assert.Contains("\"maxImageBytes\":3145728", json);
        foreach (var leak in new[] { "secret", "daily", "Daily", "stored", "temp", "Temp", "decode", "permit", "window", "concurren" })
            Assert.DoesNotContain(leak, json);
        using var doc = JsonDocument.Parse(json);
        Assert.Equal(["version", "post", "comment", "message", "search", "upload"], doc.RootElement.EnumerateObject().Select(p => p.Name).ToArray());
    }
}
