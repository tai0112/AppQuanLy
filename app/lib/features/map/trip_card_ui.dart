// Map V4 — thẻ tổng kết chuyến đi: tạo TRÊN MÁY, xem trước + chọn trường trước khi xuất. Mặc định KHÔNG có số tiền, vị trí
// chính xác, tên địa điểm; không bao giờ có ảnh hoá đơn. Sơ đồ tự vẽ (chấm rời, không nối thành đường đi), KHÔNG dùng ảnh nền
// OSM (chưa xác minh quyền xuất ảnh tile — nếu sau này dùng phải kèm "© OpenStreetMap contributors", xem HANDOVER §12).
// Vùng riêng tư (nơi quen "Tên nhạy cảm" + vùng đã lưu được đánh dấu) bị loại. Ảnh xuất là PNG đã bỏ mọi metadata. Chỉ lưu khi
// người dùng bấm; không tự chia sẻ đi đâu (người dùng tự chia sẻ từ Thư viện ảnh / Tệp).
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../../data/local_store.dart' show E;
import '../../data/logic.dart';
import '../../data/map/favorite_places.dart';
import '../../data/map/regions.dart';
import '../../data/map/trip_share.dart';
import '../../data/map/trips.dart';
import '../../data/media_download.dart' show MediaDownloadException;
import '../../data/media_saver.dart';
import '../../providers.dart';
import '../registry.dart';

/// Chụp vùng thẻ thành PNG (test thay được). Mặc định: RepaintBoundary.toImage.
Future<Uint8List> Function(RenderRepaintBoundary boundary) tripCardCapture = _capture;

Future<Uint8List> _capture(RenderRepaintBoundary b) async {
  final image = await b.toImage(pixelRatio: 2.5);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw StateError('Không tạo được ảnh');
    return data.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

/// Tên tệp xuất: không chứa tên chuyến / địa điểm.
const tripCardFileName = 'lintin-tong-ket-chuyen-di.png';

class TripCardPage extends ConsumerStatefulWidget {
  const TripCardPage({super.key, required this.tripId});
  final String tripId;

  @override
  ConsumerState<TripCardPage> createState() => _TripCardPageState();
}

class _TripCardPageState extends ConsumerState<TripCardPage> {
  final _boundary = GlobalKey();
  TripCardOptions o = const TripCardOptions();
  bool busy = false;
  int _rev = 0;

  Future<void> _export() async {
    if (busy) return;
    final ctx = _boundary.currentContext;
    final ro = ctx?.findRenderObject();
    if (ro is! RenderRepaintBoundary) return;
    setState(() => busy = true);
    Haptic.lightImpact();
    try {
      final png = stripPngMetadata(await tripCardCapture(ro));
      final msg = await MediaSaver.instance.saveImage(png, tripCardFileName, 'image/png');
      if (mounted) showToast(context, msg);
    } on MediaDownloadException catch (e) {
      if (!mounted) return;
      if (e.denied) {
        try {
          final png = stripPngMetadata(await tripCardCapture(ro));
          final msg = await MediaSaver.instance.saveToFiles(png, tripCardFileName, 'image/png');
          if (msg != null && mounted) showToast(context, msg);
        } on MediaDownloadException catch (e2) {
          if (mounted) showToast(context, e2.message, error: true);
        }
      } else if (!e.cancelled) {
        showToast(context, e.message, error: true);
      }
    } catch (_) {
      if (mounted) showToast(context, 'Không tạo được ảnh · thử lại', error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final store = ref.watchTables(const [E.trips, E.favoritePlaces]);
    final uid = ref.watch(sessionProvider.select((s) => s.userId));
    final hide = HomeLayout.of(store).hideMoney;
    final trip = TripsRepo(store, uid).byId(widget.tripId);
    final scheme = Theme.of(context).colorScheme;
    if (trip == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Thẻ tổng kết')),
        body: const Center(child: Text('Không còn chuyến đi này')),
      );
    }
    final favs = FavoritePlacesRepo(store, uid).all();
    final regions = RegionsRepo(store, uid).all();
    final pz = PrivateZonesRepo(store, uid);
    final privIds = pz.regionIds();
    final zones = PrivateZones.of(favorites: favs, regions: regions, privateRegionIds: privIds);
    final s = summarizeTrip(f, trip);
    final card = buildTripCard(s, o, zones, hideMoney: hide);
    Widget sw(String key, String title, bool value, ValueChanged<bool>? on, {String? sub}) => SwitchListTile(
      key: ValueKey('card-opt:$key'),
      contentPadding: EdgeInsets.zero,
      dense: true,
      value: value,
      onChanged: on,
      title: Text(title),
      subtitle: sub == null ? null : Text(sub),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Thẻ tổng kết')),
      bottomNavigationBar: KeyboardAvoidBottomBar(
        minimum: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: FilledButton.icon(
          key: const ValueKey('card-export'),
          onPressed: busy ? null : _export,
          icon: busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save_alt_rounded),
          label: const Text('Lưu ảnh thẻ'),
        ),
      ),
      body: ListView(
        key: ValueKey('card-page:$_rev'),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        children: [
          Text(
            'Xem trước. Thẻ được tạo trên máy; chỉ lưu khi bạn bấm "Lưu ảnh thẻ" (Thư viện ảnh / Tệp) — app không tự gửi đi đâu. '
            'Ảnh xuất đã bỏ metadata (không có vị trí, thời điểm chụp).',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: RepaintBoundary(
                key: _boundary,
                // Thẻ dùng cỡ chữ cố định để ảnh xuất ổn định (chữ lớn của máy chỉ phóng phần cài đặt).
                child: MediaQuery.withNoTextScaling(
                  child: TripCardView(data: card, f: f, currency: trip.currencyCode),
                ),
              ),
            ),
          ),
          if (card.hiddenByPrivacy > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Đã loại ${card.hiddenByPrivacy} điểm / tên nằm trong vùng riêng tư.',
                key: const ValueKey('card-hidden'),
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
          const SectionTitle('Trường trên thẻ'),
          sw('title', 'Tên chuyến đi', o.title, (v) => setState(() => o = o.copyWith(title: v))),
          sw('dates', 'Ngày đi', o.dates, (v) => setState(() => o = o.copyWith(dates: v))),
          sw('stats', 'Số ngày, số địa điểm', o.stats, (v) => setState(() => o = o.copyWith(stats: v))),
          sw('categories', 'Tỷ lệ danh mục', o.categories, (v) => setState(() => o = o.copyWith(categories: v))),
          sw(
            'diagram',
            'Sơ đồ điểm',
            o.diagram,
            (v) => setState(() => o = o.copyWith(diagram: v)),
            sub: 'Tự vẽ, không có nền bản đồ, không nối thành đường đi',
          ),
          sw(
            'amounts',
            'Số tiền',
            o.amounts && !hide,
            hide ? null : (v) => setState(() => o = o.copyWith(amounts: v)),
            sub: hide ? 'Đang ẩn số tiền — tắt "Ẩn số tiền" để chọn' : 'Mặc định tắt',
          ),
          sw('precise', 'Vị trí chính xác trên sơ đồ', o.preciseMap, (v) => setState(() => o = o.copyWith(preciseMap: v)), sub: 'Mặc định làm thô khoảng 5 km'),
          sw('names', 'Tên địa điểm', o.placeNames, (v) => setState(() => o = o.copyWith(placeNames: v)), sub: 'Mặc định tắt · không bao giờ gồm nơi riêng tư'),
          const ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: Icon(Icons.no_photography_rounded),
            title: Text('Ảnh hoá đơn: không bao giờ đưa lên thẻ'),
          ),
          const SectionTitle('Vùng riêng tư'),
          Text(
            'Điểm và tên trong các vùng này không bao giờ có trên thẻ. Nơi quen đánh dấu "Tên nhạy cảm" được tính tự động '
            '(bán kính tối thiểu $privateZoneMinRadius m).',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          for (final p in zones.places)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.shield_rounded),
              title: Text(hide ? 'Nơi riêng tư' : p.name),
              subtitle: const Text('Nơi quen "Tên nhạy cảm"'),
            ),
          for (final r in regions)
            CheckboxListTile(
              key: ValueKey('card-zone:${r.id}'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: privIds.contains(r.id),
              onChanged: (v) => setState(() {
                pz.setRegion(r.id, v == true);
                _rev++;
              }),
              title: Text(r.name),
              subtitle: Text('Vùng đã lưu · ${r.shapeLabel}'),
            ),
          if (zones.places.isEmpty && regions.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Text('Chưa có. Đánh dấu "Tên nhạy cảm" cho nơi quen (vd nhà, cơ quan) hoặc lưu vùng ở "Phân tích vùng".', style: TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }
}

/// Thẻ tổng kết (đúng thứ được xuất). Kích thước cố định để ảnh ổn định trên mọi máy.
class TripCardView extends StatelessWidget {
  const TripCardView({super.key, required this.data, required this.f, required this.currency});
  final TripCardData data;
  final Finance f;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final on = scheme.onPrimaryContainer;
    String money(double v) => f.money(v, currency);
    return Container(
      key: const ValueKey('trip-card-view'),
      width: 360,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [scheme.primaryContainer, scheme.tertiaryContainer]),
      ),
      child: DefaultTextStyle(
        style: TextStyle(color: on, fontSize: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.luggage_rounded, color: on),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    data.title ?? 'Chuyến đi',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: on),
                  ),
                ),
              ],
            ),
            if (data.dateLabel != null) Text(data.dateLabel!, key: const ValueKey('card-dates')),
            if (data.days != null || data.places != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 14,
                  runSpacing: 4,
                  children: [
                    if (data.days != null) _stat('${data.days}', 'ngày', on),
                    if (data.places != null) _stat('${data.places}', 'địa điểm', on),
                    if (data.visited != null && data.visited! > 0) _stat('${data.visited}', 'nơi đã ghé', on),
                  ],
                ),
              ),
            if (data.total != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Tổng ${money(data.total!)}${data.averagePerDay != null ? ' · TB ${money(data.averagePerDay!)}/ngày' : ''}',
                  key: const ValueKey('card-total'),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            if (data.points.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Container(
                  key: const ValueKey('card-diagram'),
                  height: 180,
                  width: double.infinity,
                  decoration: BoxDecoration(color: scheme.surface.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(16)),
                  child: CustomPaint(
                    painter: _DotsPainter(data.points, txn: scheme.primary, visited: AppColors.income),
                  ),
                ),
              ),
            if (data.categories.isNotEmpty) ...[
              const SizedBox(height: 12),
              for (final c in data.categories)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      Expanded(child: Text(c.label, maxLines: 1, overflow: TextOverflow.ellipsis)),
                      Text(
                        '${(c.share * 100).round()}%${c.amount != null ? ' · ${money(c.amount!)}' : ''}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
            ],
            if (data.placeNames.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(data.placeNames.join(' · '), key: const ValueKey('card-names'), maxLines: 3, overflow: TextOverflow.ellipsis),
              ),
            const SizedBox(height: 10),
            Text('LinTin · sơ đồ tương đối, không theo bản đồ', style: TextStyle(fontSize: 11, color: on.withValues(alpha: 0.7))),
          ],
        ),
      ),
    );
  }

  static Widget _stat(String v, String label, Color on) => Text.rich(
    TextSpan(
      children: [
        TextSpan(
          text: v,
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: on),
        ),
        TextSpan(text: ' $label'),
      ],
    ),
  );
}

/// Chấm rời trên khung tương đối (không nối điểm, không nền bản đồ).
class _DotsPainter extends CustomPainter {
  _DotsPainter(this.points, {required this.txn, required this.visited});
  final List<({double x, double y, bool visited})> points;
  final Color txn, visited;

  @override
  void paint(Canvas canvas, Size size) {
    const pad = 18.0;
    final w = size.width - pad * 2, h = size.height - pad * 2;
    final side = w < h ? w : h;
    final ox = pad + (w - side) / 2, oy = pad + (h - side) / 2;
    for (final p in points) {
      final c = Offset(ox + p.x * side, oy + p.y * side);
      canvas.drawCircle(c, p.visited ? 8 : 6, Paint()..color = (p.visited ? visited : txn).withValues(alpha: 0.85));
      canvas.drawCircle(
        c,
        p.visited ? 8 : 6,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = Colors.white,
      );
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => old.points != points || old.txn != txn || old.visited != visited;
}

/// Định dạng ngày dùng ở thẻ (giữ cho test).
String tripCardDates(Trip t) => '${Fmt.date(t.start)} – ${Fmt.date(t.end)}';
