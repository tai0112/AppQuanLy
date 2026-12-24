using LHT.Application.Features.Sync;
using System.ComponentModel;
using System.Linq.Expressions;
using System.Reflection;
using LHT.Domain.Common;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;

namespace LHT.Infrastructure.Persistence;

public class AppDbContext(DbContextOptions<AppDbContext> options) : DbContext(options), LHT.Application.Abstractions.IAppDbContext
{
    // Người dùng
    public DbSet<User> Users => Set<User>();
    public DbSet<RefreshToken> RefreshTokens => Set<RefreshToken>();
    public DbSet<Device> Devices => Set<Device>();

    // Tài chính
    public DbSet<Currency> Currencies => Set<Currency>();
    public DbSet<ExchangeRate> ExchangeRates => Set<ExchangeRate>();
    public DbSet<Account> Accounts => Set<Account>();
    public DbSet<Category> Categories => Set<Category>();
    public DbSet<Transaction> Transactions => Set<Transaction>();
    public DbSet<RecurringRule> RecurringRules => Set<RecurringRule>();
    public DbSet<Budget> Budgets => Set<Budget>();
    public DbSet<SavingsJar> SavingsJars => Set<SavingsJar>();
    public DbSet<JarTransaction> JarTransactions => Set<JarTransaction>();
    public DbSet<Debt> Debts => Set<Debt>();
    public DbSet<DebtPayment> DebtPayments => Set<DebtPayment>();
    public DbSet<NetWorthItem> NetWorthItems => Set<NetWorthItem>();
    public DbSet<NetWorthValuation> NetWorthValuations => Set<NetWorthValuation>();
    public DbSet<NetWorthSnapshot> NetWorthSnapshots => Set<NetWorthSnapshot>();
    public DbSet<FavoritePlace> FavoritePlaces => Set<FavoritePlace>();
    public DbSet<Trip> Trips => Set<Trip>();

    // File
    public DbSet<StoredFile> StoredFiles => Set<StoredFile>();
    public DbSet<Attachment> Attachments => Set<Attachment>();
    public DbSet<StorageQuota> StorageQuotas => Set<StorageQuota>();
    public DbSet<UploadReservation> UploadReservations => Set<UploadReservation>();
    public DbSet<LimitSetting> LimitSettings => Set<LimitSetting>();
    public DbSet<LimitSettingAudit> LimitSettingAudits => Set<LimitSettingAudit>();
    public DbSet<RejectionStat> RejectionStats => Set<RejectionStat>();

    // Tiện ích cá nhân
    public DbSet<ElectricityPriceTable> ElectricityPriceTables => Set<ElectricityPriceTable>();
    public DbSet<ElectricityTier> ElectricityTiers => Set<ElectricityTier>();
    public DbSet<ElectricityBill> ElectricityBills => Set<ElectricityBill>();
    public DbSet<ElectricityMeter> ElectricityMeters => Set<ElectricityMeter>();
    public DbSet<RentalProperty> RentalProperties => Set<RentalProperty>();
    public DbSet<RentalFloor> RentalFloors => Set<RentalFloor>();
    public DbSet<RentalMeter> RentalMeters => Set<RentalMeter>();
    public DbSet<RentalReading> RentalReadings => Set<RentalReading>();
    public DbSet<RentalTenant> RentalTenants => Set<RentalTenant>();
    public DbSet<RentalOccupancy> RentalOccupancies => Set<RentalOccupancy>();
    public DbSet<RentalFeeTemplate> RentalFeeTemplates => Set<RentalFeeTemplate>();
    public DbSet<RentalPeriod> RentalPeriods => Set<RentalPeriod>();
    public DbSet<RentalStatement> RentalStatements => Set<RentalStatement>();
    public DbSet<RentalBill> RentalBills => Set<RentalBill>();
    public DbSet<RentalAllocation> RentalAllocations => Set<RentalAllocation>();
    public DbSet<LoveCounter> LoveCounters => Set<LoveCounter>();
    public DbSet<CyclePeriod> CyclePeriods => Set<CyclePeriod>();
    public DbSet<CycleLog> CycleLogs => Set<CycleLog>();
    public DbSet<CycleSettings> CycleSettings => Set<CycleSettings>();
    public DbSet<AppSettings> AppSettings => Set<AppSettings>();
    public DbSet<Reminder> Reminders => Set<Reminder>();

    // Lịch trình
    public DbSet<Plan> Plans => Set<Plan>();
    public DbSet<PlanMember> PlanMembers => Set<PlanMember>();
    public DbSet<Event> Events => Set<Event>();
    public DbSet<EventPhoto> EventPhotos => Set<EventPhoto>();
    public DbSet<EventParticipant> EventParticipants => Set<EventParticipant>();
    public DbSet<EventItem> EventItems => Set<EventItem>();

    // Xã hội
    public DbSet<Friendship> Friendships => Set<Friendship>();
    public DbSet<Conversation> Conversations => Set<Conversation>();
    public DbSet<ConversationMember> ConversationMembers => Set<ConversationMember>();
    public DbSet<Message> Messages => Set<Message>();
    public DbSet<MessageHide> MessageHides => Set<MessageHide>();
    public DbSet<Post> Posts => Set<Post>();
    public DbSet<PostAudience> PostAudiences => Set<PostAudience>();
    public DbSet<PostTag> PostTags => Set<PostTag>();
    public DbSet<Comment> Comments => Set<Comment>();
    public DbSet<Reaction> Reactions => Set<Reaction>();
    public DbSet<Notification> Notifications => Set<Notification>();
    public DbSet<Report> Reports => Set<Report>();
    // Địa điểm chia sẻ (Map V5) — kho riêng, không lấy từ lịch sử tài chính
    public DbSet<SharedPlace> SharedPlaces => Set<SharedPlace>();
    public DbSet<SharedPlaceOption> SharedPlaceOptions => Set<SharedPlaceOption>();
    public DbSet<SharedPlaceVote> SharedPlaceVotes => Set<SharedPlaceVote>();
    public DbSet<SharedPlaceRsvp> SharedPlaceRsvps => Set<SharedPlaceRsvp>();
    // Chia sẻ vị trí trực tiếp (Map V6) — chỉ điểm mới nhất, không lưu đường đi
    public DbSet<LiveShare> LiveShares => Set<LiveShare>();
    public DbSet<LiveShareRecipient> LiveShareRecipients => Set<LiveShareRecipient>();

    // Phân quyền động
    public DbSet<LHT.Domain.Entities.Module> Modules => Set<LHT.Domain.Entities.Module>();
    public DbSet<Operation> Operations => Set<Operation>();
    public DbSet<Role> Roles => Set<Role>();
    public DbSet<UserRole> UserRoles => Set<UserRole>();
    public DbSet<RoleOperation> RoleOperations => Set<RoleOperation>();

    // Thị trường (giá công khai dùng chung, client chỉ đọc)
    public DbSet<MarketInstrument> MarketInstruments => Set<MarketInstrument>();
    public DbSet<MarketQuote> MarketQuotes => Set<MarketQuote>();
    public DbSet<MarketSourceStatus> MarketSourceStatuses => Set<MarketSourceStatus>();

    // Đi chợ (giá dùng chung do worker / CSV ghi; kế hoạch theo người dùng)
    public DbSet<GrocerySource> GrocerySources => Set<GrocerySource>();
    public DbSet<GrocerySourceVersion> GrocerySourceVersions => Set<GrocerySourceVersion>();
    public DbSet<GroceryStore> GroceryStores => Set<GroceryStore>();
    public DbSet<GroceryProduct> GroceryProducts => Set<GroceryProduct>();
    public DbSet<GroceryListing> GroceryListings => Set<GroceryListing>();
    public DbSet<GroceryOffer> GroceryOffers => Set<GroceryOffer>();
    public DbSet<GroceryPriceHistory> GroceryPriceHistory => Set<GroceryPriceHistory>();
    public DbSet<GroceryJob> GroceryJobs => Set<GroceryJob>();
    public DbSet<GroceryIssue> GroceryIssues => Set<GroceryIssue>();
    public DbSet<GroceryWorker> GroceryWorkers => Set<GroceryWorker>();
    public DbSet<GroceryHostPolicy> GroceryHostPolicies => Set<GroceryHostPolicy>();
    public DbSet<GroceryCrawlTarget> GroceryCrawlTargets => Set<GroceryCrawlTarget>();
    public DbSet<GroceryRunItem> GroceryRunItems => Set<GroceryRunItem>();
    public DbSet<GroceryAuditEvent> GroceryAuditEvents => Set<GroceryAuditEvent>();
    public DbSet<GrocerySettings> GrocerySettings => Set<GrocerySettings>();
    public DbSet<GroceryImage> GroceryImages => Set<GroceryImage>();
    public DbSet<GroceryImageBlob> GroceryImageBlobs => Set<GroceryImageBlob>();
    public DbSet<ShoppingPlan> ShoppingPlans => Set<ShoppingPlan>();
    public DbSet<ShoppingItem> ShoppingItems => Set<ShoppingItem>();

    // Nhật ký hệ thống
    public DbSet<ApiLog> ApiLogs => Set<ApiLog>();
    public DbSet<PushOutbox> PushOutbox => Set<PushOutbox>();

    // Quản trị dữ liệu người dùng (web): phiên truy cập + nhật ký xem / sửa
    public DbSet<DataAccessSession> DataAccessSessions => Set<DataAccessSession>();
    public DbSet<DataAccessAudit> DataAccessAudits => Set<DataAccessAudit>();

    public bool IsRelationalDatabase => Database.IsRelational();

    public void SetCommandTimeout(TimeSpan timeout)
    {
        if (Database.IsRelational()) Database.SetCommandTimeout(timeout);
    }

    public async Task<long?> MinActiveRowVersionAsync(CancellationToken ct = default)
    {
        if (Database.ProviderName?.Contains("SqlServer", StringComparison.OrdinalIgnoreCase) != true) return null;
        // binary(8) → bigint: big-endian, khớp NumberToBytesConverter<long> của cột PhienBanDongBo
        return await Database.SqlQueryRaw<long>("SELECT CAST(MIN_ACTIVE_ROWVERSION() AS bigint) AS [Value]").SingleAsync(ct);
    }

    /// <summary>Thời gian chờ khoá ứng dụng (ms). Test đặt nhỏ để kiểm tra nhánh hết giờ.</summary>
    public int AppLockTimeoutMs { get; set; } = 10_000;

    /// <summary>
    /// Lấy khoá độc quyền <paramref name="resource"/> trong transaction hiện tại (sp_getapplock, LockOwner = Transaction).
    /// Đọc MÃ TRẢ VỀ: 0/1 = có khoá; -1 hết giờ, -2 bị huỷ, -3 deadlock → ném <see cref="AppLockException"/> (503, thử lại được)
    /// để thao tác cần khoá không chạy; -999 (tham số / không có transaction) → lỗi lập trình.
    /// </summary>
    public Task AcquireAppLockAsync(string resource, CancellationToken ct = default) => AcquireAppLockAsync(resource, false, ct);

    public async Task AcquireAppLockAsync(string resource, bool shared, CancellationToken ct = default)
    {
        if (Database.ProviderName?.Contains("SqlServer", StringComparison.OrdinalIgnoreCase) != true) return;
        if (Database.CurrentTransaction is null)
            throw new InvalidOperationException($"AcquireAppLockAsync({resource}) phải chạy trong transaction (LockOwner = Transaction)");

        var res = new Microsoft.Data.SqlClient.SqlParameter("@res", System.Data.SqlDbType.NVarChar, 255) { Value = resource };
        var timeout = new Microsoft.Data.SqlClient.SqlParameter("@timeout", System.Data.SqlDbType.Int) { Value = AppLockTimeoutMs };
        var rc = new Microsoft.Data.SqlClient.SqlParameter("@rc", System.Data.SqlDbType.Int) { Direction = System.Data.ParameterDirection.Output };
        await Database.ExecuteSqlRawAsync(
            shared
                ? "DECLARE @r int; EXEC @r = sp_getapplock @Resource = @res, @LockMode = 'Shared', @LockOwner = 'Transaction', @LockTimeout = @timeout; SET @rc = @r;"
                : "DECLARE @r int; EXEC @r = sp_getapplock @Resource = @res, @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = @timeout; SET @rc = @r;",
            [res, timeout, rc], ct);

        var result = rc.Value is int v ? v : -999;
        if (result >= 0) return;
        ct.ThrowIfCancellationRequested(); // -2 do chính yêu cầu bị huỷ → huỷ, không báo "bận"
        if (result == -999) throw new InvalidOperationException($"sp_getapplock({resource}) lỗi tham số / phiên (-999)");
        throw new LHT.Application.Common.AppLockException(resource, result);
    }

    private static readonly HashSet<Type> SyncedTypes = [.. SyncService.Entities.Select(e => e.Type)];

    /// <summary>Tên cột dạng văn bản dài → nvarchar(max).</summary>
    private static readonly HashSet<string> LongTextColumns =
        ["Content", "Note", "Description", "Body", "Bio", "RRule", "RequestBody", "ResponseBody", "ErrorMessage", "QueryString"];

    protected override void ConfigureConventions(ModelConfigurationBuilder builder)
    {
        // Tiền: decimal(19,4). Chuỗi mặc định nvarchar(500).
        builder.Properties<decimal>().HavePrecision(19, 4);
        builder.Properties<decimal?>().HavePrecision(19, 4);
        builder.Properties<string>().HaveMaxLength(500);
    }

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        modelBuilder.ApplyConfigurationsFromAssembly(typeof(AppDbContext).Assembly);

        foreach (var entityType in modelBuilder.Model.GetEntityTypes())
        {
            var clr = entityType.ClrType;
            if (!typeof(BaseEntity).IsAssignableFrom(clr)) continue;
            var entity = modelBuilder.Entity(clr);

            // Id do app sinh (UUID v7), DB không tự sinh.
            entity.Property(nameof(BaseEntity.Id)).ValueGeneratedNever();

            // Bảng được đồng bộ: cột rowversion (SQL Server tự tăng ở MỌI lệnh ghi, kể cả worker / SQL trực tiếp) làm cursor pull.
            // Thuộc tính ẩn (không nằm trong entity / JSON / SetValues), không phải concurrency token.
            if (SyncedTypes.Contains(clr))
            {
                entity.Property<long>(SyncService.SyncVersionProperty)
                    .HasColumnType("rowversion")
                    .HasConversion(new Microsoft.EntityFrameworkCore.Storage.ValueConversion.NumberToBytesConverter<long>())
                    .ValueGeneratedOnAddOrUpdate()
                    .IsConcurrencyToken(false)
                    .HasComment("Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");
                if (typeof(OwnedEntity).IsAssignableFrom(clr))
                    entity.HasIndex(nameof(OwnedEntity.UserId), SyncService.SyncVersionProperty);
                else
                    entity.HasIndex(SyncService.SyncVersionProperty);
            }

            // Tên bảng/cột tiếng Việt không dấu + mô tả tiếng Việt có dấu → MS_Description.
            var tableDesc = clr.GetCustomAttribute<DescriptionAttribute>()?.Description;
            entity.ToTable(DbNames.Table(clr), t => { if (tableDesc is not null) t.HasComment(tableDesc); });
            foreach (var prop in entityType.GetProperties())
            {
                prop.SetColumnName(DbNames.Column(clr, prop.Name));
                var desc = prop.PropertyInfo?.GetCustomAttribute<DescriptionAttribute>()?.Description;
                if (desc is not null) prop.SetComment(desc);

                if (prop.ClrType == typeof(string) &&
                    (prop.Name.EndsWith("Json") || LongTextColumns.Contains(prop.Name)))
                    prop.SetMaxLength(null);
            }

            // Lọc bỏ bản ghi đã xoá mềm khỏi mọi truy vấn.
            entity.HasQueryFilter(SoftDeleteFilter(clr));

            // Bản ghi thuộc người dùng: index phục vụ đồng bộ (pull theo UpdatedAt).
            // Công nợ (Debt / DebtPayment) không dùng khoá ngoại ở tầng CSDL.
            if (typeof(OwnedEntity).IsAssignableFrom(clr))
            {
                if (clr != typeof(Debt) && clr != typeof(DebtPayment))
                    entity.HasOne(typeof(User)).WithMany().HasForeignKey(nameof(OwnedEntity.UserId));
                entity.HasIndex(nameof(OwnedEntity.UserId), nameof(BaseEntity.UpdatedAt));
            }
            else
            {
                entity.HasIndex(nameof(BaseEntity.UpdatedAt));
            }
        }

        // Không xoá dây chuyền: dùng xoá mềm, đồng thời tránh lỗi "multiple cascade paths" của SQL Server.
        foreach (var fk in modelBuilder.Model.GetEntityTypes().SelectMany(e => e.GetForeignKeys()))
            fk.DeleteBehavior = DeleteBehavior.Restrict;
    }

    private static LambdaExpression SoftDeleteFilter(Type type)
    {
        var p = Expression.Parameter(type, "e");
        var body = Expression.Equal(
            Expression.Property(p, nameof(ISoftDelete.DeletedAt)),
            Expression.Constant(null, typeof(DateTimeOffset?)));
        return Expression.Lambda(body, p);
    }
}
