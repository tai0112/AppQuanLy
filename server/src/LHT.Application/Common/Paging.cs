namespace LHT.Application.Common;

/// <summary>Phép tính offset phân trang an toàn: nhân bằng long, vượt miền int (OFFSET / Skip) → lỗi validation 400 thay vì tràn số thành offset âm.</summary>
public static class Paging
{
    /// <param name="page">Trang đã chuẩn hoá (≥ 1).</param>
    /// <param name="pageSize">Kích thước trang đã chuẩn hoá (≥ 1).</param>
    public static int Offset(int page, int pageSize)
    {
        var offset = ((long)page - 1) * pageSize;
        if (offset is < 0 or > int.MaxValue)
            throw new AppException(ErrorCodes.Validation, "Số trang vượt giới hạn", 400, new { page = "Số trang quá lớn" });
        return (int)offset;
    }
}
