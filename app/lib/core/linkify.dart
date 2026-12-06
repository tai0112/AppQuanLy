/// Nhận diện liên kết trong văn bản tin nhắn — thuần Dart, không mạng (không tự tải xem trước để tránh theo dõi / SSRF).
///
/// Chính sách:
///  - Chỉ nhận `http://`, `https://` và `www.` (chuẩn hoá thành `https://`).
///  - Giữ nguyên văn bản gốc (Unicode, query, fragment, xuống dòng); chỉ đánh dấu đoạn là liên kết.
///  - Không ăn dấu câu cuối câu (. , ; : ! ? …) và dấu ngoặc đóng không cân bằng.
///  - Chỉ mở được khi scheme là http/https và có host — mọi `javascript:`, `data:`, `file:`, `intent:`… đều bị chặn.
library;

/// Một đoạn văn bản: [url] != null nghĩa là liên kết (đã chuẩn hoá), [text] là chữ gốc hiển thị.
class LinkSegment {
  const LinkSegment(this.text, [this.url, this.href]);
  final String text;
  final Uri? url;

  /// Chuỗi liên kết nguyên văn để sao chép / mở (www. → https://), giữ Unicode, query, fragment.
  final String? href;
  bool get isLink => url != null;

  @override
  String toString() => isLink ? '[$text→$url]' : text;
}

// Bắt đầu ở đầu chuỗi hoặc sau ký tự không phải chữ/số (tránh "xhttp://", "abc.www.").
final _candidate = RegExp(r'(?<![\p{L}\p{N}_@./])(?:https?://|www\.)[^\s<>"]+', caseSensitive: false, unicode: true);

const _trailingPunct = '.,;:!?\'"…。、，！？」』】›»';
const _pairs = {')': '(', ']': '[', '}': '{'};

/// Bỏ dấu câu / ngoặc đóng thừa ở cuối URL.
String _trimTrailing(String s) {
  var out = s;
  while (out.isNotEmpty) {
    final last = out[out.length - 1];
    if (_trailingPunct.contains(last)) {
      out = out.substring(0, out.length - 1);
      continue;
    }
    final open = _pairs[last];
    if (open != null) {
      final opens = open.allMatches(out).length;
      final closes = last.allMatches(out).length;
      if (closes > opens) {
        out = out.substring(0, out.length - 1);
        continue;
      }
    }
    break;
  }
  return out;
}

/// Chỉ cho mở liên kết web thật: scheme http/https và có host.
Uri? safeLinkUri(String raw) {
  final u = Uri.tryParse(raw.trim());
  if (u == null) return null;
  final scheme = u.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  if (u.host.isEmpty) return null;
  return u;
}

/// Liên kết có dấu hiệu đáng ngờ (che giấu tên miền thật): có userinfo (`https://ngân-hàng.vn@evil.com`),
/// tên miền punycode, hoặc địa chỉ IP trần. Không khẳng định liên kết khác là an toàn.
bool isSuspiciousLink(Uri u) {
  if (u.userInfo.isNotEmpty) return true;
  final h = u.host.toLowerCase();
  if (h.split('.').any((p) => p.startsWith('xn--'))) return true;
  if (RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(h) || h.contains(':')) return true;
  return false;
}

/// Tách văn bản thành các đoạn chữ thường / liên kết theo đúng thứ tự.
List<LinkSegment> parseLinks(String text) {
  final out = <LinkSegment>[];
  var pos = 0;
  for (final m in _candidate.allMatches(text)) {
    final raw = _trimTrailing(m.group(0)!);
    if (raw.isEmpty) continue;
    final normalized = raw.toLowerCase().startsWith('www.') ? 'https://$raw' : raw;
    final uri = safeLinkUri(normalized);
    // "www." trơn / "http://" không có host → giữ là chữ
    if (uri == null || (!uri.host.contains('.') && uri.host != 'localhost')) continue;
    if (m.start > pos) out.add(LinkSegment(text.substring(pos, m.start)));
    out.add(LinkSegment(raw, uri, normalized));
    pos = m.start + raw.length;
  }
  if (pos < text.length) out.add(LinkSegment(text.substring(pos)));
  return out;
}

/// Các liên kết (đã chuẩn hoá) trong văn bản — dùng cho menu "Mở / Sao chép liên kết".
List<String> extractLinks(String text) => [
  for (final s in parseLinks(text))
    if (s.href != null) s.href!,
];
