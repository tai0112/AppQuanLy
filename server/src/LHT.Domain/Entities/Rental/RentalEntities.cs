using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

// Nhà cho thuê & quyết toán dịch vụ (điện, nước, mạng, thang máy, bảo dưỡng…).
// Dữ liệu offline-first: app tính phiếu / quyết toán, server lưu + kiểm tra chủ sở hữu, tham chiếu, giá trị và xung đột phiên bản.
// Chỉ số công tơ dùng decimal(18,3); tiền decimal(19,4) theo quy ước chung.

[Description("Nhà cho thuê")]
public class RentalProperty : OwnedEntity
{
    [Description("Tên nhà")] public string Name { get; set; } = null!;
    [Description("Địa chỉ (tuỳ chọn)")] public string? Address { get; set; }
    [Description("Tiền tệ của nhà (MVP: VND)")] public string CurrencyCode { get; set; } = "VND";
    [Description("Ngày chốt chỉ số hằng tháng (1–31, NULL = không nhắc)")] public byte? ReadingDay { get; set; }
    [Description("Ngày hạn thu hằng tháng (1–31, NULL = không đặt)")] public byte? DueDay { get; set; }
    [Description("Thứ tự hiển thị")] public int SortOrder { get; set; }
    [Description("Đã lưu trữ (không xoá dữ liệu đã tham chiếu)")] public bool IsArchived { get; set; }
    [Description("Ghi chú")] public string? Note { get; set; }
}

[Description("Tầng của nhà cho thuê (tên tuỳ ý: Tầng 1, Hầm, Lửng…)")]
public class RentalFloor : OwnedEntity
{
    [Description("Nhà")] public Guid PropertyId { get; set; }
    [Description("Tên tầng")] public string Name { get; set; } = null!;
    [Description("Thứ tự hiển thị (đổi thứ tự không đổi Id)")] public int SortOrder { get; set; }
    [Description("Đã lưu trữ")] public bool IsArchived { get; set; }
    [Description("Ghi chú")] public string? Note { get; set; }
}

[Description("Công tơ của nhà cho thuê (điện / nước), thuộc tầng hoặc khu chung")]
public class RentalMeter : OwnedEntity
{
    [Description("Nhà")] public Guid PropertyId { get; set; }
    [Description("Tầng (NULL = khu chung / công tơ tổng)")] public Guid? FloorId { get; set; }
    [Description("Loại: 1=điện, 2=nước")] public byte MeterType { get; set; } = 1;
    [Description("Tên công tơ")] public string Name { get; set; } = null!;
    [Description("Đơn vị đo (kWh, m³)")] public string Unit { get; set; } = "kWh";
    [Description("Số seri (tuỳ chọn)")] public string? Serial { get; set; }
    [Description("Số chữ số thập phân của chỉ số (0–3)")] public byte Precision { get; set; } = 1;
    [Description("Giới hạn quay vòng (vd 99999.9), NULL = không quay vòng")] public decimal? RolloverLimit { get; set; }
    [Description("Công tơ tổng chứa công tơ này (NULL = không có)")] public Guid? ParentMeterId { get; set; }
    [Description("Dùng để tính tiền thu (công tơ tổng và con không cùng tính)")] public bool BillingSource { get; set; } = true;
    [Description("Ngày lắp")] public DateOnly? InstalledOn { get; set; }
    [Description("Ngày tháo")] public DateOnly? RemovedOn { get; set; }
    [Description("Công tơ ở màn Tiền điện cũ đã chuyển sang (để đối chiếu, không tự gán)")] public Guid? LegacyMeterId { get; set; }
    [Description("Thứ tự hiển thị")] public int SortOrder { get; set; }
    [Description("Đã lưu trữ")] public bool IsArchived { get; set; }
    [Description("Ghi chú")] public string? Note { get; set; }
}

[Description("Chỉ số công tơ nhà cho thuê")]
public class RentalReading : OwnedEntity
{
    [Description("Công tơ")] public Guid MeterId { get; set; }
    [Description("Ngày đọc số")] public DateOnly ReadOn { get; set; }
    [Description("Loại: 1=định kỳ, 2=bàn giao, 3=số đầu công tơ mới, 4=số cuối công tơ cũ (thay), 5=sau quay vòng")] public byte ReadingKind { get; set; } = 1;
    [Description("Giá trị chỉ số (decimal, không làm tròn)")] public decimal Value { get; set; }
    [Description("Ảnh công tơ (tuỳ chọn)")] public Guid? FileId { get; set; }
    [Description("Ghi chú")] public string? Note { get; set; }
}

[Description("Người thuê (không cần tài khoản LinTin)")]
public class RentalTenant : OwnedEntity
{
    [Description("Tên người thuê")] public string Name { get; set; } = null!;
    [Description("Số điện thoại (tuỳ chọn)")] public string? Phone { get; set; }
    [Description("Đã lưu trữ")] public bool IsArchived { get; set; }
    [Description("Ghi chú")] public string? Note { get; set; }
}

[Description("Phạm vi thuê: người thuê dùng tầng nào, từ ngày nào đến ngày nào")]
public class RentalOccupancy : OwnedEntity
{
    [Description("Người thuê")] public Guid TenantId { get; set; }
    [Description("Nhà")] public Guid PropertyId { get; set; }
    [Description("Tầng")] public Guid FloorId { get; set; }
    [Description("Hiệu lực từ ngày")] public DateOnly EffectiveFrom { get; set; }
    [Description("Hiệu lực đến ngày (NULL = đang thuê)")] public DateOnly? EffectiveTo { get; set; }
    [Description("Số người ở (phân bổ theo số người)")] public int Headcount { get; set; } = 1;
    [Description("Ghi chú")] public string? Note { get; set; }
}

[Description("Mẫu khoản phí dịch vụ của nhà (thu độc lập với hoá đơn chi)")]
public class RentalFeeTemplate : OwnedEntity
{
    [Description("Nhà")] public Guid PropertyId { get; set; }
    [Description("Tên khoản")] public string Name { get; set; } = null!;
    [Description("Nhóm: 1=điện, 2=nước, 3=mạng, 4=thang máy, 5=bảo dưỡng, 6=vệ sinh/rác, 7=tiền thuê, 9=khác")] public byte FeeGroup { get; set; }
    [Description("Cách thu: 1=cố định, 2=theo công tơ, 3=số lượng × đơn giá, 4=nhập tay, 5=phần trăm")] public byte Method { get; set; } = 1;
    [Description("Số tiền / đơn giá / phần trăm tuỳ cách thu")] public decimal Amount { get; set; }
    [Description("Loại công tơ khi thu theo công tơ: 1=điện, 2=nước")] public byte? MeterType { get; set; }
    [Description("Phân bổ: 1=mỗi người thuê, 2=mỗi tầng thuê, 3=chia đều, 4=theo số người, 5=tỷ lệ, 6=theo tiêu thụ, 7=nhập tay")] public byte Allocation { get; set; } = 1;
    [Description("Chu kỳ thu (tháng)")] public byte CycleMonths { get; set; } = 1;
    [Description("Áp dụng từ kỳ")] public DateOnly StartPeriod { get; set; }
    [Description("Ngừng áp dụng từ kỳ (NULL = còn áp dụng)")] public DateOnly? EndPeriod { get; set; }
    [Description("Các khoản làm cơ sở tính phần trăm (JSON mảng Id, không gồm khoản phần trăm)")] public string? PercentBaseJson { get; set; }
    [Description("Tỷ lệ theo người thuê (JSON {tenantId: %})")] public string? RatiosJson { get; set; }
    [Description("Lịch sử đơn giá theo kỳ (JSON [{from, amount}])")] public string? RateHistoryJson { get; set; }
    [Description("Thứ tự")] public int SortOrder { get; set; }
    [Description("Đã lưu trữ")] public bool IsArchived { get; set; }
    [Description("Ghi chú")] public string? Note { get; set; }
}

[Description("Kỳ thu tiền dịch vụ (mỗi nhà một kỳ / tháng)")]
public class RentalPeriod : OwnedEntity
{
    [Description("Nhà")] public Guid PropertyId { get; set; }
    [Description("Kỳ (ngày đầu tháng)")] public DateOnly Period { get; set; }
    [Description("Ngày bắt đầu kỳ")] public DateOnly StartDate { get; set; }
    [Description("Ngày kết thúc kỳ")] public DateOnly EndDate { get; set; }
    [Description("Trạng thái: 1=đang mở, 2=đã quyết toán")] public byte Status { get; set; } = 1;
    [Description("Phiên bản (tăng mỗi lần chốt / mở lại) — phát hiện xung đột hai thiết bị")] public int Revision { get; set; }
    [Description("Thời điểm quyết toán")] public DateTimeOffset? SettledAt { get; set; }
    [Description("Kết quả quyết toán đã chốt (JSON)")] public string? SettlementJson { get; set; }
    [Description("Xử lý chênh lệch: 1=giữ, 2=hoàn lại, 3=chuyển kỳ sau, 4=chủ nhà bù, 5=thu bổ sung")] public byte? Resolution { get; set; }
    [Description("Lịch sử chốt / mở lại (JSON)")] public string? HistoryJson { get; set; }
    [Description("Ghi chú")] public string? Note { get; set; }
}

[Description("Phiếu thu tiền dịch vụ gửi người thuê (snapshot khi phát hành)")]
public class RentalStatement : OwnedEntity
{
    [Description("Kỳ thu")] public Guid PeriodId { get; set; }
    [Description("Người thuê")] public Guid TenantId { get; set; }
    [Description("Trạng thái: 1=nháp, 2=đã phát hành, 3=đã huỷ")] public byte Status { get; set; } = 1;
    [Description("Phiên bản phiếu (sửa sau phát hành tăng phiên bản)")] public int Revision { get; set; }
    [Description("Thời điểm phát hành")] public DateTimeOffset? IssuedAt { get; set; }
    [Description("Hạn thanh toán")] public DateOnly? DueDate { get; set; }
    [Description("Đã gửi lúc (người dùng tự đánh dấu)")] public DateTimeOffset? SentAt { get; set; }
    [Description("Kênh gửi (tuỳ chọn)")] public string? SentChannel { get; set; }
    [Description("Tổng phải thu (= tổng các dòng)")] public decimal Total { get; set; }
    [Description("Các dòng phí đã snapshot (JSON)")] public string? LinesJson { get; set; }
    [Description("Lịch sử phiên bản (JSON)")] public string? HistoryJson { get; set; }
    [Description("Ghi chú")] public string? Note { get; set; }
}

[Description("Hoá đơn thực tế của nhà cung cấp (EVN, nước, mạng…) thuộc kỳ dịch vụ")]
public class RentalBill : OwnedEntity
{
    [Description("Kỳ thu")] public Guid PeriodId { get; set; }
    [Description("Nhóm phí")] public byte FeeGroup { get; set; }
    [Description("Khoản phí (tuỳ chọn)")] public Guid? FeeTemplateId { get; set; }
    [Description("Nhà cung cấp")] public string? Supplier { get; set; }
    [Description("Số hoá đơn")] public string? BillNo { get; set; }
    [Description("Giá trị hoá đơn")] public decimal Amount { get; set; }
    [Description("Trạng thái dữ liệu: 1=đã nhập, 2=xác nhận không phát sinh")] public byte DataStatus { get; set; } = 1;
    [Description("Hạn trả")] public DateOnly? DueDate { get; set; }
    [Description("Ảnh hoá đơn")] public Guid? FileId { get; set; }
    [Description("Nhóm hoá đơn chia nhiều kỳ (cùng một hoá đơn gốc)")] public Guid? SplitGroupId { get; set; }
    [Description("Ghi chú")] public string? Note { get; set; }
}

[Description("Phân bổ giao dịch thực thu / thực chi cho phiếu thu hoặc hoá đơn")]
public class RentalAllocation : OwnedEntity
{
    [Description("Giao dịch thu / chi thật")] public Guid TransactionId { get; set; }
    [Description("Đối tượng: 1=phiếu thu, 2=hoá đơn")] public byte TargetType { get; set; }
    [Description("Phiếu thu / hoá đơn")] public Guid TargetId { get; set; }
    [Description("Kỳ thu")] public Guid PeriodId { get; set; }
    [Description("Số tiền phân bổ")] public decimal Amount { get; set; }
    [Description("Ghi chú")] public string? Note { get; set; }
}
