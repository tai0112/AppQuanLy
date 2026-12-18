import 'package:flutter/material.dart';

/// Một biểu tượng chọn được cho nút thao tác nhanh: ID ổn định (lưu trong `buttonIcons`) ↔ Material (preview Flutter)
/// ↔ SF Symbol (widget iOS). Swift có bản sao `WidgetIconCode.symbols` trong ios/LHTWidget/LHTWidget.swift —
/// test/widget_v3_more_test.dart so khớp ID + tên SF Symbol hai bên. Chỉ dùng SF Symbol có từ iOS 15 trở xuống.
/// Android: vector Material `res/drawable/lht_wi_<id>.xml` + bảng `WidgetIconRes.ICONS` (WidgetCharts.kt) — test/widget_android_icons_test.dart
/// kiểm tra đủ drawable và ánh xạ Kotlin cho mọi ID.
class WidgetIcon {
  const WidgetIcon(this.id, this.label, this.sf, this.material);
  final String id;
  final String label;
  final String sf;
  final IconData material;
}

abstract final class WidgetIcons {
  /// Bộ biểu tượng tuyển chọn. Chỉ thêm mới, không đổi ID đã phát hành.
  static const all = <WidgetIcon>[
    WidgetIcon('plus', 'Cộng', 'plus.circle.fill', Icons.add_circle_rounded),
    WidgetIcon('minus', 'Trừ', 'minus.circle.fill', Icons.remove_circle_rounded),
    WidgetIcon('wallet', 'Ví', 'wallet.pass.fill', Icons.account_balance_wallet_rounded),
    WidgetIcon('cash', 'Tiền mặt', 'banknote.fill', Icons.payments_rounded),
    WidgetIcon('card', 'Thẻ', 'creditcard.fill', Icons.credit_card_rounded),
    WidgetIcon('cart', 'Giỏ hàng', 'cart.fill', Icons.shopping_cart_rounded),
    WidgetIcon('bag', 'Mua sắm', 'bag.fill', Icons.shopping_bag_rounded),
    WidgetIcon('food', 'Ăn uống', 'fork.knife', Icons.restaurant_rounded),
    WidgetIcon('coffee', 'Cà phê', 'cup.and.saucer.fill', Icons.local_cafe_rounded),
    WidgetIcon('car', 'Xe', 'car.fill', Icons.directions_car_rounded),
    WidgetIcon('fuel', 'Xăng', 'fuelpump.fill', Icons.local_gas_station_rounded),
    WidgetIcon('house', 'Nhà', 'house.fill', Icons.house_rounded),
    WidgetIcon('bolt', 'Điện', 'bolt.fill', Icons.bolt_rounded),
    WidgetIcon('gift', 'Quà', 'gift.fill', Icons.card_giftcard_rounded),
    WidgetIcon('heart', 'Tim', 'heart.fill', Icons.favorite_rounded),
    WidgetIcon('star', 'Sao', 'star.fill', Icons.star_rounded),
    WidgetIcon('bell', 'Chuông', 'bell.fill', Icons.notifications_rounded),
    WidgetIcon('calendar', 'Lịch', 'calendar', Icons.calendar_month_rounded),
    WidgetIcon('camera', 'Máy ảnh', 'camera.fill', Icons.photo_camera_rounded),
    WidgetIcon('doc', 'Hoá đơn', 'doc.text.viewfinder', Icons.document_scanner_rounded),
    WidgetIcon('chart', 'Biểu đồ', 'chart.pie.fill', Icons.pie_chart_rounded),
    WidgetIcon('book', 'Sách', 'book.fill', Icons.menu_book_rounded),
    WidgetIcon('pill', 'Thuốc', 'pills.fill', Icons.medication_rounded),
    WidgetIcon('plane', 'Du lịch', 'airplane', Icons.flight_rounded),
    WidgetIcon('chat', 'Tin nhắn', 'bubble.left.and.bubble.right.fill', Icons.forum_rounded),
  ];

  static final Map<String, WidgetIcon> _byId = {for (final i in all) i.id: i};

  static WidgetIcon? byId(Object? id) => _byId[id];
}
