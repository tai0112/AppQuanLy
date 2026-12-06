using LHT.Application.Features.Reminders;
using Microsoft.Extensions.Configuration;
using Xunit;

namespace LHT.Tests;

/// <summary>Cấu hình nhắc chung (appsettings "Reminders"): mặc định, ràng buộc, giữ bản hợp lệ gần nhất, binder không nhân đôi list.</summary>
public class ReminderConfigTests
{
    [Fact]
    public void Mac_dinh_hop_le()
    {
        var c = new ReminderConfig(new ReminderOptions());
        Assert.Empty(c.LastErrors);
        Assert.Equal([0, 1, 7], c.Current.ImportantDefaultDays);
        Assert.Equal("09:00", c.Current.ImportantDefaultTime);
        Assert.Equal(60, c.Current.MaxPending);
        Assert.Equal(ReminderConfig.MaxMarks, c.Current.ImportantMaxMarks);
        Assert.False(string.IsNullOrEmpty(c.Current.Version));
    }

    [Fact]
    public void Doc_tu_appsettings_khong_noi_them_list()
    {
        var cfg = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["Reminders:ImportantDefaultDays:0"] = "3",
            ["Reminders:ImportantDefaultDays:1"] = "0",
            ["Reminders:ImportantDefaultTime"] = "8:30",
            ["Reminders:RetryBackoffSeconds:0"] = "60",
        }).Build();
        var o = cfg.GetSection("Reminders").Get<ReminderOptions>()!;
        var c = new ReminderConfig(o);
        Assert.Empty(c.LastErrors);
        Assert.Equal([0, 3], c.Current.ImportantDefaultDays);
        Assert.Equal("08:30", c.Current.ImportantDefaultTime);
        Assert.Equal([60], c.Current.RetryBackoffSeconds);
        Assert.Equal([0, 1, 3, 7, 15, 30], c.Current.ImportantDayOptions);
    }

    [Fact]
    public void Cau_hinh_sai_giu_ban_truoc()
    {
        var c = new ReminderConfig(new ReminderOptions { ImportantDefaultTime = "07:00" });
        var before = c.Current;
        Assert.False(c.Apply(new ReminderOptions { MaxPending = 100, ImportantDefaultTime = "25:00", ImportantDefaultDays = [400] }));
        Assert.Contains(c.LastErrors, e => e.Contains("MaxPending"));
        Assert.Contains(c.LastErrors, e => e.Contains("HH:mm"));
        Assert.Contains(c.LastErrors, e => e.Contains("0..365"));
        Assert.Same(before, c.Current);
        Assert.False(c.Apply(new ReminderOptions { ImportantDefaultDays = [2], ImportantDayOptions = [0, 1] }));
        Assert.Contains(c.LastErrors, e => e.Contains("ImportantDayOptions"));
    }
}
