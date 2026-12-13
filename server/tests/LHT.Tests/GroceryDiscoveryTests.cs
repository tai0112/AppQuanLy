using LHT.Application.Features.Grocery;
using LHT.Infrastructure.Grocery;
using Xunit;

namespace LHT.Tests;

public class GroceryDiscoveryTests
{
    [Fact]
    public void ExpandCatalogPreservesPilotAndStoreAndDeduplicatesSku()
    {
        var cfg = GroceryCatalog.DefaultConfig("winmart")!;
        var old = cfg.Paths.ToList();
        Assert.True(WinMartCatalog.Extend(cfg, WinMartCatalog.Bundled()) >= 200);
        Assert.Equal(old, cfg.Paths.Take(old.Count));
        Assert.Equal(0, WinMartCatalog.Extend(cfg, WinMartCatalog.Bundled()));
        Assert.Equal(cfg.Paths.Count, cfg.MaxPages);
        Assert.Empty(SourceConfigValidator.Validate("winmart-next", cfg, ["winmart.vn"], null));
        Assert.False(cfg.Stores.Single().BranchVerified);
        Assert.All(WinMartCatalog.Bundled(), p => Assert.Equal(p, WinMartCatalog.ProductPath(p)));
    }

    [Fact]
    public void ReadOnlyLinksWithinScope()
    {
        var result = WinMartDiscovery.Read("""
            <a href="/products/rau--s1?storeCode=123">OK</a>
            <a href="https://winmart.vn/products/rau-khac--s1">same id</a>
            <a href="//other.test/products/rau--s2">wrong</a>
            <a href="/rau--c123?page=2">sau</a>
            <a href="/login">login</a>
            <a href="/products/unknown">bad</a>
            """);
        Assert.Equal("/products/rau--s1", Assert.Single(result.Products));
        Assert.Equal("/rau--c123?page=2", Assert.Single(result.Categories));
        Assert.False(WinMartDiscovery.IsIndex("//other.test/a--c1"));
        Assert.False(WinMartDiscovery.IsIndex("/checkout"));
    }

    [Fact]
    public void ParseSitemapAndLimit()
    {
        var result = WinMartDiscovery.Read("""<urlset xmlns="urn:test"><url><loc>https://winmart.vn/products/ga--s1</loc></url></urlset>""");
        Assert.Equal("/products/ga--s1", Assert.Single(result.Products));
        var cfg = new SourceConfigDoc { Host = "winmart.vn" };
        Assert.Equal(500, WinMartCatalog.Extend(cfg, Enumerable.Range(1, 550).Select(i => $"/products/rau--s{i}")));
    }

    [Fact]
    public async Task RateLimitDoesNotReplacePreviousSnapshot()
    {
        var f = new FakeFetcher();
        f.Status("https://winmart.vn/sitemap.xml", 429);
        var tmp = Directory.CreateTempSubdirectory();
        try
        {
            var file = Path.Combine(tmp.FullName, "winmart.json");
            File.WriteAllText(file, "previous");
            Assert.Equal(3, await WinMartDiscovery.DiscoverAsync(f, ["/sitemap.xml"], tmp.FullName, default));
            Assert.Equal("previous", File.ReadAllText(file));
        }
        finally { tmp.Delete(true); }
    }

    [Theory]
    [InlineData(GroceryConst.Err.RobotsUnavailable, "deferred")]
    [InlineData(GroceryConst.Err.RobotsDisallow, "blocked")]
    public async Task RobotsStopsBatchAndKeepsCheckpoint(string error, string expected)
    {
        var cfg = GroceryCatalog.DefaultConfig("winmart")!;
        var urls = cfg.Paths.Select(p => cfg.UrlFor(p, null)).ToList();
        var f = new FakeFetcher();
        f.Pages[urls[1].ToString()] = () => FetchResult.Error(FetchStatus.Failed, error);
        var runner = new GroceryRunner(f, GroceryRegistration.Adapters, TimeProvider.System, (_, _) => Task.CompletedTask);
        var req = new RunRequest("winmart", "winmart-next", cfg, urls, 1, 3, TimeSpan.Zero, "fixture", "test");
        var report = await runner.RunAsync(req, new MemoryRunSink(), default);
        Assert.Single(f.Calls);
        Assert.Equal(expected, report.Outcome);
        Assert.Equal(1, report.NextCheckpoint);
        f.Pages.Clear();
        f.Calls.Clear();
        await runner.RunAsync(req, new MemoryRunSink(), default);
        Assert.Equal(2, f.Calls.Count);
    }
}
