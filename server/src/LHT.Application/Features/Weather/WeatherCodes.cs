namespace LHT.Application.Features.Weather;

/// <summary>
/// Mã thời tiết WMO (bảng "WMO Weather interpretation codes" trong tài liệu Open-Meteo) → mã điều kiện nội bộ + mô tả tiếng Việt.
/// App ánh xạ mã điều kiện + ngày/đêm sang biểu tượng. Mã lạ hoặc thiếu → "unknown" (không bao giờ đoán là trời nắng).
/// </summary>
public static class WeatherCodes
{
    public const string Unknown = "unknown";

    public static (string Condition, string DescriptionVi) Map(int? code) => code switch
    {
        0 => ("clear", "Trời quang"),
        1 => ("mostly_clear", "Ít mây"),
        2 => ("partly_cloudy", "Có mây"),
        3 => ("overcast", "Nhiều mây"),
        45 => ("fog", "Sương mù"),
        48 => ("fog", "Sương mù đọng băng"),
        51 => ("drizzle", "Mưa phùn nhẹ"),
        53 => ("drizzle", "Mưa phùn"),
        55 => ("drizzle", "Mưa phùn dày"),
        56 => ("freezing_drizzle", "Mưa phùn băng giá nhẹ"),
        57 => ("freezing_drizzle", "Mưa phùn băng giá"),
        61 => ("rain", "Mưa nhỏ"),
        63 => ("rain", "Mưa vừa"),
        65 => ("rain", "Mưa to"),
        66 => ("freezing_rain", "Mưa băng giá nhẹ"),
        67 => ("freezing_rain", "Mưa băng giá"),
        71 => ("snow", "Tuyết rơi nhẹ"),
        73 => ("snow", "Tuyết rơi"),
        75 => ("snow", "Tuyết rơi dày"),
        77 => ("snow_grains", "Hạt tuyết"),
        80 => ("showers", "Mưa rào nhẹ"),
        81 => ("showers", "Mưa rào"),
        82 => ("showers", "Mưa rào rất to"),
        85 => ("snow_showers", "Mưa tuyết nhẹ"),
        86 => ("snow_showers", "Mưa tuyết"),
        95 => ("thunderstorm", "Dông"),
        96 => ("thunderstorm_hail", "Dông kèm mưa đá nhỏ"),
        99 => ("thunderstorm_hail", "Dông kèm mưa đá"),
        _ => (Unknown, "Chưa rõ"),
    };
}
