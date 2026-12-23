using System.Buffers.Binary;
using System.Text;

namespace LHT.Infrastructure.Services;

/// <summary>
/// Đọc CẤU TRÚC tệp HEIF/HEIC (ISO BMFF) mà không giải mã HEVC — SkiaSharp trên Windows / Linux không có bộ giải mã HEVC.
/// Kiểm tra: hộp ftyp đầu tệp có brand HEIF; cây hộp hợp lệ (kích thước nằm trong tệp, độ sâu / số hộp có trần);
/// meta có hdlr 'pict', iinf, iloc, iprp/ipco với ít nhất một ispe; có dữ liệu ảnh (mdat hoặc idat).
/// Trả về kích thước ảnh lớn nhất (ảnh chính / lưới), số mục, tổng điểm ảnh qua mọi ispe. Chỉ đọc phần đầu và cây hộp, không cấp bộ đệm theo
/// kích thước khai báo.
/// </summary>
public static class HeifProbe
{
    public sealed record Result(int Width, int Height, int Items, long TotalPixels);

    private static readonly HashSet<string> Brands = ["heic", "heix", "hevc", "hevx", "mif1", "msf1", "heim", "heis"];
    private const int MaxDepth = 8;
    private const int MaxBoxes = 20_000;

    /// <summary>null = không phải HEIF hợp lệ (hỏng / cụt / thiếu hộp bắt buộc).</summary>
    public static Result? Read(Stream s)
    {
        var length = s.Length;
        var st = new State();
        try
        {
            // ftyp phải là hộp đầu tiên
            if (!TryHeader(s, 0, length, out var type, out var size, out var hdr) || type != "ftyp" || size < hdr + 8) return null;
            var ftyp = ReadBytes(s, hdr, (int)Math.Min(size - hdr, 256));
            var brands = new List<string> { Encoding.ASCII.GetString(ftyp, 0, 4) };
            for (var i = 8; i + 4 <= ftyp.Length; i += 4) brands.Add(Encoding.ASCII.GetString(ftyp, i, 4));
            if (!brands.Any(Brands.Contains)) return null;
            if (!Walk(s, size, length, 0, st, null)) return null;
        }
        catch (Exception e) when (e is IOException or ArgumentException or EndOfStreamException or OverflowException)
        {
            return null;
        }
        if (!st.Pict || !st.Iinf || !st.Iloc || !st.Data || st.Ispe.Count == 0) return null;
        var best = st.Ispe.MaxBy(x => (long)x.W * x.H);
        if (best.W <= 0 || best.H <= 0) return null;
        return new Result(best.W, best.H, Math.Max(st.Items, 1), st.Ispe.Sum(x => (long)x.W * x.H));
    }

    private sealed class State
    {
        public int Boxes;
        public bool Pict, Iinf, Iloc, Data;
        public int Items;
        public readonly List<(int W, int H)> Ispe = [];
    }

    private static readonly HashSet<string> Containers = ["meta", "iprp", "ipco", "moov", "trak", "mdia", "minf", "stbl", "dinf"];

    private static bool Walk(Stream s, long start, long end, int depth, State st, string? parent)
    {
        if (depth > MaxDepth) return false;
        var pos = start;
        while (pos < end)
        {
            if (++st.Boxes > MaxBoxes) return false;
            if (!TryHeader(s, pos, end, out var type, out var size, out var hdr)) return false;
            var body = pos + hdr;
            var bodyLen = size - hdr;
            switch (type)
            {
                case "meta":
                    // FullBox: 4 byte version / flags rồi tới hộp con
                    if (bodyLen < 4 || !Walk(s, body + 4, pos + size, depth + 1, st, type)) return false;
                    break;
                case "hdlr":
                    if (bodyLen >= 12 && Encoding.ASCII.GetString(ReadBytes(s, body + 8, 4)) == "pict") st.Pict = true;
                    break;
                case "iinf":
                    if (bodyLen < 6) return false;
                    var v = ReadBytes(s, body, 1)[0];
                    var cnt = v == 0 ? BinaryPrimitives.ReadUInt16BigEndian(ReadBytes(s, body + 4, 2)) : (long)BinaryPrimitives.ReadUInt32BigEndian(ReadBytes(s, body + 4, 4));
                    if (cnt > int.MaxValue) return false;
                    st.Items = (int)cnt;
                    st.Iinf = true;
                    break;
                case "iloc":
                    st.Iloc = true;
                    break;
                case "idat":
                case "mdat":
                    if (bodyLen > 0) st.Data = true;
                    break;
                case "ispe":
                    if (parent != "ipco" || bodyLen < 12) return false;
                    var wh = ReadBytes(s, body + 4, 8);
                    var w = BinaryPrimitives.ReadUInt32BigEndian(wh.AsSpan(0, 4));
                    var h = BinaryPrimitives.ReadUInt32BigEndian(wh.AsSpan(4, 4));
                    if (w > int.MaxValue || h > int.MaxValue) return false;
                    st.Ispe.Add(((int)w, (int)h));
                    break;
                default:
                    if (Containers.Contains(type) && !Walk(s, body, pos + size, depth + 1, st, type)) return false;
                    break;
            }
            pos += size;
        }
        return pos == end;
    }

    private static bool TryHeader(Stream s, long pos, long end, out string type, out long size, out int hdr)
    {
        type = "";
        size = 0;
        hdr = 8;
        if (end - pos < 8) return false;
        var h = ReadBytes(s, pos, 8);
        size = BinaryPrimitives.ReadUInt32BigEndian(h.AsSpan(0, 4));
        type = Encoding.ASCII.GetString(h, 4, 4);
        if (size == 1)
        {
            if (end - pos < 16) return false;
            var big = BinaryPrimitives.ReadUInt64BigEndian(ReadBytes(s, pos + 8, 8));
            if (big > long.MaxValue) return false;
            size = (long)big;
            hdr = 16;
        }
        else if (size == 0) size = end - pos; // tới hết vùng cha
        return size >= hdr && pos + size <= end;
    }

    private static byte[] ReadBytes(Stream s, long pos, int count)
    {
        var b = new byte[count];
        s.Position = pos;
        s.ReadExactly(b);
        return b;
    }
}
