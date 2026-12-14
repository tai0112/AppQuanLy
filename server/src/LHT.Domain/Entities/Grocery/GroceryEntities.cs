using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

// Đi chợ theo ngân sách. Dữ liệu giá là DÙNG CHUNG (không thuộc người dùng, client chỉ đọc qua API, không đi qua đồng bộ);
// kế hoạch đi chợ thuộc từng người dùng (ShoppingPlan / ShoppingItem). Tiền VND lưu số nguyên đồng (long), không dùng double.

/// <summary>Một nguồn giá (siêu thị / website / nhập CSV). Bật thu thập và bật hiển thị là HAI quyết định riêng.</summary>
[Description("Đi chợ: nguồn giá (siêu thị, CSV) và trạng thái thu thập / hiển thị")]
public class GrocerySource : BaseEntity
{
    [Description("Mã nguồn ổn định: winmart, go, bhx, thanhlong, csv")]
    public string Key { get; set; } = null!;

    [Description("Tên hiển thị")]
    public string Name { get; set; } = null!;

    [Description("Loại bộ đọc đã đăng ký trong code: winmart-next, jsonld, css, csv-manual (nhiều nguồn dùng chung được)")]
    public string AdapterKey { get; set; } = "csv-manual";

    [Description("Phiên bản cấu hình đang chạy (NULL = chưa kích hoạt / cần cấu hình)")]
    public int? ActiveConfigVersion { get; set; }

    [Description("Trang chủ của nguồn")]
    public string? HomeUrl { get; set; }

    [Description("Hostname được phép tải (phân tách dấu phẩy), lấy từ cấu hình vận hành")]
    public string? AllowedHosts { get; set; }

    [Description("URL điều khoản trang bán hàng đã kiểm tra")]
    public string? TermsUrl { get; set; }

    [Description("Cho phép worker thu thập tự động")]
    public bool CollectEnabled { get; set; }

    [Description("Cho phép hiển thị giá của nguồn này cho người dùng")]
    public bool DisplayEnabled { get; set; }

    [Description("Trạng thái thu thập: pilot, approved, blocked, js_required, manual_only")]
    public string CollectStatus { get; set; } = "pilot";

    [Description("Trạng thái hiển thị: unverified, approved, denied")]
    public string DisplayStatus { get; set; } = "unverified";

    [Description("Dẫn chứng kiểm tra (robots, điều khoản, giới hạn) — không chứa dữ liệu cá nhân")]
    public string? EvidenceNote { get; set; }

    [Description("Ngày kiểm tra điều khoản / robots gần nhất (UTC)")]
    public DateTimeOffset? CheckedAt { get; set; }

    [Description("Bật lịch thu thập tự động")]
    public bool ScheduleEnabled { get; set; }

    [Description("Giờ chạy theo giờ Việt Nam, HH:mm")]
    public string ScheduleTime { get; set; } = "05:30";

    [Description("Khoảng cách tối thiểu giữa hai yêu cầu tới cùng host (giây)")]
    public int MinDelaySeconds { get; set; } = 5;

    [Description("Tạm dừng thu thập tới thời điểm này (429, 403, parser hỏng)")]
    public DateTimeOffset? PausedUntil { get; set; }

    [Description("Lý do tạm dừng")]
    public string? PauseReason { get; set; }

    [Description("Lần chạy gần nhất")]
    public DateTimeOffset? LastRunAt { get; set; }

    [Description("Lần chạy thành công gần nhất")]
    public DateTimeOffset? LastSuccessAt { get; set; }

    [Description("Mã lỗi lần chạy gần nhất")]
    public string? LastErrorCode { get; set; }

    [Description("Phiên bản parser")]
    public string? ParserVersion { get; set; }

    [Description("Giá cũ hơn số giờ này không dùng cho giỏ (theo cấu hình đang chạy, NULL = mặc định hệ thống)")]
    public int? MaxPriceAgeHours { get; set; }

    /// <summary>Quyền VẬN HÀNH: worker được tải ảnh sản phẩm của nguồn này (mặc định tắt; không tự bật hàng loạt).</summary>
    [Description("Cho phép worker tải ảnh sản phẩm của nguồn (mặc định tắt)")]
    public bool ImagesCollect { get; set; }

    /// <summary>Quyền CÔNG BỐ: app được hiện ảnh đã duyệt của nguồn (tách riêng với hiện giá DisplayEnabled).</summary>
    [Description("Cho phép app hiện ảnh đã duyệt của nguồn (tách riêng với hiện giá)")]
    public bool ImagesDisplay { get; set; }
}

/// <summary>Phạm vi bán: chi nhánh đã xác minh, hoặc phạm vi web mặc định (không xác minh được chi nhánh → giá tham khảo).</summary>
[Description("Đi chợ: cửa hàng / phạm vi bán của một nguồn")]
public class GroceryStore : BaseEntity
{
    [Description("Nguồn")]
    public Guid SourceId { get; set; }

    [Description("Mã phạm vi trong nguồn, không null (vd web-default, csv:q1)")]
    public string Code { get; set; } = null!;

    [Description("Tên hiển thị")]
    public string Name { get; set; } = null!;

    [Description("Khu vực (mã tỉnh / VN)")]
    public string Region { get; set; } = "VN";

    [Description("Kênh: online, instore")]
    public string Channel { get; set; } = "online";

    [Description("Mã cửa hàng tại nguồn (nếu có)")]
    public string? ExternalCode { get; set; }

    [Description("Đã có bằng chứng giá thuộc đúng chi nhánh này")]
    public bool BranchVerified { get; set; }

    [Description("Địa chỉ (nếu có)")]
    public string? Address { get; set; }

    [Description("Đang dùng")]
    public bool IsActive { get; set; } = true;
}

/// <summary>Nguyên liệu chuẩn (trứng gà, đậu hũ, rau lá…). Gợi ý giỏ chỉ so sánh trong cùng nguyên liệu và đơn vị.</summary>
[Description("Đi chợ: nguyên liệu chuẩn để ghép sản phẩm các nguồn")]
public class GroceryProduct : BaseEntity
{
    [Description("Mã ổn định: egg, tofu, leafy, pork, rice…")]
    public string Key { get; set; } = null!;

    [Description("Tên hiển thị")]
    public string Name { get; set; } = null!;

    [Description("Nhóm: egg, tofu, veg, meat, rice, other")]
    public string Group { get; set; } = "other";

    [Description("Đơn vị gốc: piece, g, ml, bunch")]
    public string BaseUnit { get; set; } = "g";

    [Description("Từ khoá không dấu để ghép tự động (phân tách |)")]
    public string? Keywords { get; set; }

    [Description("Từ khoá loại trừ không dấu (phân tách |)")]
    public string? ExcludeKeywords { get; set; }

    public int SortOrder { get; set; }
}

/// <summary>Một SKU / biến thể của nguồn: tên gốc, quy cách, trạng thái ghép với nguyên liệu chuẩn.</summary>
[Description("Đi chợ: sản phẩm theo nguồn (SKU, quy cách, ghép nguyên liệu)")]
public class GroceryListing : BaseEntity
{
    public Guid SourceId { get; set; }

    [Description("Nguyên liệu chuẩn đã ghép (NULL = chưa ghép)")]
    public Guid? ProductId { get; set; }

    [Description("SKU tại nguồn")]
    public string SourceSku { get; set; } = null!;

    [Description("Biến thể / đơn vị bán tại nguồn (HOP, KG, GOI…)")]
    public string Variant { get; set; } = "";

    [Description("Tên gốc tại nguồn")]
    public string Name { get; set; } = null!;

    public string? Brand { get; set; }

    [Description("Mã vạch GTIN dạng chuỗi (nếu có)")]
    public string? Gtin { get; set; }

    [Description("Lượng tịnh mỗi gói theo đơn vị PackUnit (NULL = chưa rõ)")]
    public decimal? PackQuantity { get; set; }

    [Description("Đơn vị lượng tịnh: piece, g, ml, bunch")]
    public string? PackUnit { get; set; }

    [Description("Số gói trong một đơn vị bán")]
    public int PackCount { get; set; } = 1;

    [Description("Hàng cân ký (giá theo kg, lượng thực tế theo lần cân)")]
    public bool IsWeighed { get; set; }

    [Description("URL trang sản phẩm công khai")]
    public string? Url { get; set; }

    [Description("Trạng thái ghép: auto, confirmed, rejected, none")]
    public string MatchStatus { get; set; } = "none";

    [Description("ETag lần tải trước")]
    public string? Etag { get; set; }

    [Description("Last-Modified lần tải trước")]
    public string? LastModifiedHeader { get; set; }

    [Description("Dữ liệu thử (fixture) — không hiển thị ở production")]
    public bool IsTest { get; set; }

    /// <summary>URL ảnh đọc từ CHÍNH trang / mục của mặt hàng này (đúng nguồn + SKU + biến thể). Chỉ ghi khi nguồn bật tải ảnh.</summary>
    [Description("URL ảnh gốc đọc từ đúng mặt hàng (chỉ ghi khi nguồn bật tải ảnh)")]
    public string? ImageSourceUrl { get; set; }
}

/// <summary>Giá HIỆN HÀNH của một SKU tại một phạm vi + kênh + loại giá. Lịch sử thay đổi nằm ở <see cref="GroceryPriceHistory"/>.</summary>
[Description("Đi chợ: giá hiện hành theo SKU, phạm vi, kênh, loại giá")]
public class GroceryOffer : BaseEntity
{
    public Guid ListingId { get; set; }
    public Guid StoreId { get; set; }

    [Description("Kênh: online, instore")]
    public string Channel { get; set; } = "online";

    [Description("Loại giá: regular, promo, member, combo")]
    public string PriceType { get; set; } = "regular";

    [Description("Giá hiện tại (đồng)")]
    public long PriceVnd { get; set; }

    [Description("Giá gốc / gạch ngang (đồng)")]
    public long? ListPriceVnd { get; set; }

    [Description("Tồn kho: in_stock, out_of_stock, unknown")]
    public string Availability { get; set; } = "unknown";

    [Description("Điều kiện áp dụng (số lượng, hội viên…)")]
    public string? Conditions { get; set; }

    [Description("Lần đầu thấy giá này")]
    public DateTimeOffset ObservedAt { get; set; }

    [Description("Lần gần nhất xác nhận giá vẫn vậy")]
    public DateTimeOffset ConfirmedAt { get; set; }

    [Description("Hết hiệu lực (ưu đãi)")]
    public DateTimeOffset? ValidUntil { get; set; }

    [Description("Nguồn chứng cứ: crawl, csv, manual")]
    public string Origin { get; set; } = "crawl";

    [Description("URL chứng cứ")]
    public string? EvidenceUrl { get; set; }

    [Description("Giá mới nghi bất thường đang chờ duyệt (giá hiện hành giữ nguyên)")]
    public long? PendingPriceVnd { get; set; }

    [Description("Lý do chờ duyệt")]
    public string? PendingReason { get; set; }

    public DateTimeOffset? PendingAt { get; set; }

    [Description("Dữ liệu thử (fixture)")]
    public bool IsTest { get; set; }
}

/// <summary>Lịch sử thay đổi giá / tồn / điều kiện — chỉ thêm khi có thay đổi. Một lượt chạy ghi tối đa một dòng cho mỗi giá.</summary>
[Description("Đi chợ: lịch sử thay đổi giá (chỉ thêm khi đổi)")]
public class GroceryPriceHistory : BaseEntity
{
    public Guid OfferId { get; set; }
    public long PriceVnd { get; set; }
    public long? ListPriceVnd { get; set; }
    public string Availability { get; set; } = "unknown";
    public string? Conditions { get; set; }
    public DateTimeOffset ObservedAt { get; set; }

    [Description("Khoá lượt chạy (chống ghi trùng khi chạy lại)")]
    public string RunKey { get; set; } = null!;
}

/// <summary>Hàng đợi / lượt thu thập. Nhận việc bằng UPDATE có điều kiện + lease; checkpoint để chạy tiếp sau khi bị ngắt.</summary>
[Description("Đi chợ: lượt thu thập (hàng đợi SQL, lease, checkpoint)")]
public class GroceryJob : BaseEntity
{
    public Guid SourceId { get; set; }

    [Description("Phạm vi (cửa hàng) của lượt")]
    public string ScopeKey { get; set; } = "web-default";

    [Description("Kỳ chạy: sched:yyyy-MM-dd hoặc manual:<id> — duy nhất cùng nguồn + phạm vi")]
    public string RunKey { get; set; } = null!;

    [Description("schedule, manual, cli")]
    public string Trigger { get; set; } = "manual";

    [Description("queued, running, succeeded, partial, failed, deferred, canceled")]
    public string Status { get; set; } = "queued";

    public string? LeaseOwner { get; set; }
    public DateTimeOffset? LeaseUntil { get; set; }
    public DateTimeOffset? HeartbeatAt { get; set; }

    [Description("Số URL đã xử lý xong (chạy tiếp từ đây)")]
    public int Checkpoint { get; set; }

    public int UrlCount { get; set; }
    public int ReadCount { get; set; }
    public int OkCount { get; set; }
    public int FailedCount { get; set; }
    public int SkippedCount { get; set; }
    public int Attempts { get; set; }
    public string? ErrorCode { get; set; }
    public DateTimeOffset? StartedAt { get; set; }
    public DateTimeOffset? FinishedAt { get; set; }
    public string? ParserVersion { get; set; }

    [Description("Người yêu cầu chạy tay")]
    public Guid? RequestedBy { get; set; }

    [Description("Giới hạn số URL của lượt")]
    public int? Limit { get; set; }

    public bool IsTest { get; set; }

    [Description("crawl (ghi giá) hoặc preview (chạy thử, chỉ lưu báo cáo tạm)")]
    public string Kind { get; set; } = "crawl";

    [Description("Phiên bản cấu hình nguồn dùng cho lượt này")]
    public int? ConfigVersion { get; set; }

    [Description("Báo cáo tạm của lượt chạy thử (tối đa 10 mặt hàng, không phải bảng giá)")]
    public string? ReportJson { get; set; }

    [Description("Tham số lượt (URL mẫu khảo sát, số mẫu xem thử…) — không chứa bí mật")]
    public string? InputJson { get; set; }

    [Description("Quản trị yêu cầu dừng: worker dừng trước yêu cầu mạng kế tiếp")]
    public DateTimeOffset? CancelRequestedAt { get; set; }
}

/// <summary>
/// Phiên bản cấu hình của một nguồn (dữ liệu thuần JSON có schema — không DLL, không script). Bất biến sau khi tạo:
/// sửa quy tắc = tạo phiên bản mới, phải chạy thử đạt mới được kích hoạt. Giữ mọi phiên bản để quay lại bản tốt gần nhất.
/// </summary>
[Description("Đi chợ: phiên bản cấu hình nguồn (nháp, chạy thử, kích hoạt, quay lại)")]
public class GrocerySourceVersion : BaseEntity
{
    public Guid SourceId { get; set; }

    [Description("Số phiên bản tăng dần trong nguồn")]
    public int Version { get; set; }

    [Description("Loại bộ đọc của phiên bản")]
    public string AdapterKey { get; set; } = null!;

    [Description("Cấu hình JSON (schema 1)")]
    public string ConfigJson { get; set; } = null!;

    [Description("SHA-256 cấu hình đã chuẩn hoá — chống kích hoạt bản đã bị thay sau khi thử")]
    public string ConfigHash { get; set; } = null!;

    [Description("draft, testing, passed, failed, active, retired")]
    public string Status { get; set; } = "draft";

    public Guid? TestJobId { get; set; }
    public DateTimeOffset? TestedAt { get; set; }
    public string? TestSummary { get; set; }
    public Guid? CreatedBy { get; set; }
    public Guid? ActivatedBy { get; set; }
    public DateTimeOffset? ActivatedAt { get; set; }
    public string? ChangeNote { get; set; }
}

[Description("Đi chợ: lỗi thu thập theo trang (đã làm sạch)")]
public class GroceryIssue : BaseEntity
{
    public Guid? JobId { get; set; }
    public Guid SourceId { get; set; }
    public string? Url { get; set; }
    public string Code { get; set; } = null!;
    public string? Detail { get; set; }
    public DateTimeOffset OccurredAt { get; set; }
}

/// <summary>Nhịp sống của tiến trình worker (API dùng để báo worker offline).</summary>
[Description("Đi chợ: tiến trình worker và nhịp sống")]
public class GroceryWorker : BaseEntity
{
    public string InstanceId { get; set; } = null!;
    public string HostName { get; set; } = null!;
    public string? Version { get; set; }
    public string? Os { get; set; }
    public string Mode { get; set; } = "loop";
    public DateTimeOffset StartedAt { get; set; }
    public DateTimeOffset HeartbeatAt { get; set; }

    [Description("Khả năng của worker (schema, bộ đọc, kiểu tìm trang) — API dùng để báo thiếu bộ đọc")]
    public string? CapabilitiesJson { get; set; }
}

/// <summary>Kế hoạch đi chợ của một người: đầu vào, snapshot giá, trạng thái mua, giao dịch đã tạo.</summary>
[Description("Đi chợ: kế hoạch đi chợ của người dùng")]
public class ShoppingPlan : OwnedEntity
{
    public string Name { get; set; } = null!;
    public long BudgetVnd { get; set; }
    public int ReservePercent { get; set; }
    public Guid? StoreId { get; set; }
    public string? InputJson { get; set; }
    public string? ResultJson { get; set; }
    public DateTimeOffset PriceSnapshotAt { get; set; }

    [Description("planned, shopping, done")]
    public string Status { get; set; } = "planned";

    [Description("Giao dịch chi đã tạo từ kế hoạch (chống tạo trùng)")]
    public Guid? TransactionId { get; set; }

    [Description("Phiên bản (chống ghi đè đồng thời)")]
    public int Revision { get; set; }
}

[Description("Đi chợ: món cần mua trong kế hoạch")]
public class ShoppingItem : OwnedEntity
{
    public Guid PlanId { get; set; }
    public string ProductKey { get; set; } = null!;
    public string Name { get; set; } = null!;
    public Guid? ListingId { get; set; }
    public Guid? OfferId { get; set; }
    public int Packs { get; set; }
    public string? PackLabel { get; set; }
    public long? UnitPriceVnd { get; set; }
    public long? EstimatedVnd { get; set; }
    public long? ActualVnd { get; set; }
    public bool IsBought { get; set; }
    public bool IsEstimate { get; set; }
    public int SortOrder { get; set; }
}

/// <summary>
/// Chính sách tên miền dùng chung cho API và worker: chỉ miền <c>approved</c> mới được tải. Thu hồi có hiệu lực trước yêu cầu mạng kế tiếp.
/// Danh sách cấm cấp máy chủ (Grocery:BlockedHosts) luôn thắng. Bộ đếm theo ngày + lượt tải kế tiếp = giới hạn chung cho mọi worker.
/// </summary>
[Description("Đi chợ: chính sách tên miền được phép thu thập (duyệt / thu hồi, giới hạn tốc độ)")]
public class GroceryHostPolicy : BaseEntity
{
    [Description("Tên miền chính xác (chữ thường, không cổng)")]
    public string Host { get; set; } = null!;

    [Description("pending, approved, revoked")]
    public string Status { get; set; } = "pending";

    [Description("Tiền tố đường dẫn được phép, phân tách dấu phẩy (NULL = toàn miền)")]
    public string? PathPrefixes { get; set; }

    [Description("Giãn cách tối thiểu giữa hai yêu cầu tới miền (giây, mọi worker)")]
    public int MinDelaySeconds { get; set; } = 5;

    [Description("Ngân sách yêu cầu mỗi ngày (giờ VN) cho toàn miền, gồm chạy thử, phân trang và thử lại")]
    public int MaxRequestsPerDay { get; set; } = 1000;

    [Description("URL điều kiện sử dụng đã đọc")]
    public string? TermsUrl { get; set; }

    [Description("Căn cứ duyệt (robots, điều khoản, mục đích)")]
    public string? Basis { get; set; }

    public Guid? RequestedBy { get; set; }
    public Guid? ReviewedBy { get; set; }
    public DateTimeOffset? ReviewedAt { get; set; }

    [Description("Lý do duyệt / thu hồi gần nhất")]
    public string? ReviewNote { get; set; }

    [Description("admin hoặc appsettings (chuyển một lần từ Grocery:ApprovedHosts)")]
    public string CreatedFrom { get; set; } = "admin";

    [Description("Ngày đếm (yyyy-MM-dd giờ VN)")]
    public string? UsageDay { get; set; }

    [Description("Số yêu cầu đã cấp trong ngày")]
    public int UsageCount { get; set; }

    [Description("Thời điểm sớm nhất được gửi yêu cầu kế tiếp tới miền (UTC)")]
    public DateTimeOffset? NextFetchAt { get; set; }
}

/// <summary>
/// Mục tiêu thu thập (URL sản phẩm hoặc trang danh sách) tìm được bởi bước khám phá — tách khỏi ConfigJson, không giới hạn 500 đường dẫn.
/// Khoá: nguồn + phạm vi + phiên bản + băm URL. Lượt cập nhật giá lấy mục đến hạn theo lô, đẩy hạn sau khi xử lý → luân phiên, không quay lại lô đầu.
/// </summary>
[Description("Đi chợ: mục tiêu thu thập (URL đã khám phá, lịch đến hạn)")]
public class GroceryCrawlTarget : BaseEntity
{
    public Guid SourceId { get; set; }
    public string ScopeKey { get; set; } = "web-default";
    public int ConfigVersion { get; set; }

    [Description("product (trang chi tiết) hoặc page (trang danh sách đọc nhiều mặt hàng)")]
    public string TargetKind { get; set; } = "product";

    [Description("URL chuẩn hoá (https, bỏ tham số theo dõi, giữ biến thể / chi nhánh)")]
    public string Url { get; set; } = null!;

    [Description("SHA-256 của URL chuẩn hoá")]
    public string UrlHash { get; set; } = null!;

    [Description("Mã sản phẩm đọc được (để hợp nhất URL trùng)")]
    public string? Sku { get; set; }

    [Description("active, duplicate, error")]
    public string Status { get; set; } = "active";

    public DateTimeOffset FirstSeenAt { get; set; }
    public DateTimeOffset LastSeenAt { get; set; }
    public DateTimeOffset? LastAttemptAt { get; set; }
    public DateTimeOffset? LastSuccessAt { get; set; }

    [Description("Đến hạn cập nhật lúc (UTC)")]
    public DateTimeOffset NextDueAt { get; set; }

    public int ErrorCount { get; set; }
    public string? LastErrorCode { get; set; }
    public string? Etag { get; set; }
    public string? LastModifiedHeader { get; set; }
    public bool IsTest { get; set; }
}

/// <summary>Danh sách mục của một lượt, cố định trước khi chạy (thêm liên kết giữa chừng không làm lệch checkpoint).</summary>
[Description("Đi chợ: mục cố định của một lượt cập nhật / khám phá")]
public class GroceryRunItem : BaseEntity
{
    public Guid JobId { get; set; }
    public int Position { get; set; }
    public Guid? TargetId { get; set; }
    public string Url { get; set; } = null!;

    [Description("pending, ok, failed, skipped")]
    public string Status { get; set; } = "pending";

    public int Attempts { get; set; }
    public string? ErrorCode { get; set; }
    public DateTimeOffset? FinishedAt { get; set; }
}

/// <summary>Nhật ký quản trị Đi chợ: ai, làm gì, phiên bản nào, khi nào, vì sao. Không lưu cookie, mật khẩu hay HTML thô.</summary>
[Description("Đi chợ: nhật ký thao tác quản trị")]
public class GroceryAuditEvent : BaseEntity
{
    public Guid? ActorUserId { get; set; }

    [Description("source.create, version.activate, host.approve, host.revoke, job.cancel…")]
    public string Action { get; set; } = null!;

    public Guid? SourceId { get; set; }
    public Guid? HostPolicyId { get; set; }
    public int? ConfigVersion { get; set; }
    public string? Reason { get; set; }

    [Description("Thay đổi chính (JSON ngắn)")]
    public string? DetailJson { get; set; }

    public DateTimeOffset OccurredAt { get; set; }
}

/// <summary>Cài đặt chung Đi chợ (một dòng). Sửa trên app; chưa có dòng → dùng giá trị trong appsettings (Grocery:StaleHours, Grocery:MaxChangePercent).</summary>
[Description("Đi chợ: cài đặt chung (một dòng, sửa trên app)")]
public class GrocerySettings : BaseEntity
{
    [Description("Giá xác nhận cũ hơn số giờ này = giá tham khảo")]
    public double StaleHours { get; set; } = 24;

    [Description("Giá mới lệch quá % này so với giá đã xác minh → chờ duyệt, giữ giá cũ")]
    public double MaxChangePercent { get; set; } = 50;
}

/// <summary>
/// Ảnh thu nhỏ của MỘT mặt hàng nguồn (đúng nguồn + SKU + biến thể qua ListingId — không bao giờ mượn ảnh SKU gần giống).
/// SQL giữ tham chiếu (mã băm tệp), nguồn gốc, phiên bản, trạng thái duyệt; nội dung WebP nằm trong kho tệp ảnh (DiChoAnhTep).
/// </summary>
[Description("Đi chợ: ảnh sản phẩm (tham chiếu tệp, nguồn, phiên bản, trạng thái duyệt)")]
public class GroceryImage : BaseEntity
{
    public Guid ListingId { get; set; }
    public Guid SourceId { get; set; }

    [Description("crawl = worker tải từ trang nguồn, upload = quản trị tải lên")]
    public string Origin { get; set; } = "crawl";

    [Description("URL ảnh gốc đã tải (crawl)")]
    public string? SourceUrl { get; set; }

    [Description("queued, pending (chờ duyệt), approved, hidden, failed, revoked")]
    public string Status { get; set; } = "queued";

    [Description("Tăng mỗi lần đổi nội dung → URL ảnh mới, bộ nhớ đệm cũ tự hết dùng")]
    public int Version { get; set; }

    [Description("SHA-256 của tệp WebP (khoá tới DiChoAnhTep)")]
    public string? Hash { get; set; }

    public int Width { get; set; }
    public int Height { get; set; }
    public int SizeBytes { get; set; }
    public string? ErrorCode { get; set; }
    public int Attempts { get; set; }
    public DateTimeOffset? FetchedAt { get; set; }
    public DateTimeOffset? NextAttemptAt { get; set; }
    public Guid? ReviewedBy { get; set; }
    public DateTimeOffset? ReviewedAt { get; set; }
}

/// <summary>Kho tệp ảnh thu nhỏ của LinTin (WebP ~192 px, 15–40 KB), khử trùng theo mã băm. Lưu trong SQL để API và worker
/// (hai tài khoản dịch vụ khác nhau trên Windows) cùng đọc / ghi mà không cần thư mục dùng chung.</summary>
[Description("Đi chợ: tệp ảnh thu nhỏ WebP (khử trùng theo mã băm)")]
public class GroceryImageBlob : BaseEntity
{
    public string Hash { get; set; } = null!;
    public string ContentType { get; set; } = "image/webp";
    public byte[] Bytes { get; set; } = [];
    public int Width { get; set; }
    public int Height { get; set; }
    public int SizeBytes { get; set; }
}
