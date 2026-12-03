import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers.dart';
import 'registry.dart';
import 'home.dart';

class HomeSettingsPage extends ConsumerStatefulWidget {
  const HomeSettingsPage({super.key});
  @override
  ConsumerState<HomeSettingsPage> createState() => _HomeSettingsPageState();
}

class _HomeSettingsPageState extends ConsumerState<HomeSettingsPage> {
  late HomeLayout layout;
  late String original;
  bool saved = false;
  bool get dirty => layout.toJson().toString() != original;
  @override
  void initState() {
    super.initState();
    layout = HomeLayout.of(ref.read(storeProvider));
    original = layout.toJson().toString();
  }

  void preset(List<String> visible) {
    setState(() {
      layout = HomeLayout(
        order: [...visible, ...HomeLayout.labels.keys.where((id) => !visible.contains(id))],
        hidden: HomeLayout.labels.keys.where((id) => !visible.contains(id)).toSet(),
        compact: layout.compact,
        detailed: layout.detailed,
        hideMoney: layout.hideMoney,
        recentCount: layout.recentCount,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: saved || !dirty,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final discard = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('Bỏ thay đổi?'), content: const Text('Cấu hình chưa được lưu.'), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Tiếp tục chỉnh sửa')), TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Bỏ thay đổi'))]));
        if (discard == true && mounted) {
          setState(() => saved = true);
          WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) Navigator.of(context).pop(); });
        }
      },
      child: Scaffold(
      appBar: AppBar(title: const Text('Cấu hình trang chủ'), actions: [
        IconButton(tooltip: 'Xem trước', icon: const Icon(Icons.visibility_outlined), onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => Scaffold(appBar: AppBar(title: const Text('Xem trước trang chủ')), body: HomePage(previewLayout: layout))))),
      ]),
      body: ReorderableListView(
        padding: const EdgeInsets.all(16),
        buildDefaultDragHandles: false,
        header: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Mẫu bố cục', style: TextStyle(fontWeight: FontWeight.bold)),
          Wrap(spacing: 8, children: [
            ActionChip(label: const Text('Tài chính'), onPressed: () => preset(['balance', 'quick', 'chart', 'budgets', 'jars', 'recent', 'utilities'])),
            ActionChip(label: const Text('Tối giản'), onPressed: () => preset(['balance', 'quick', 'utilities'])),
            ActionChip(label: const Text('Cuộc sống'), onPressed: () => preset(['today', 'quick', 'utilities', 'love', 'balance'])),
            ActionChip(label: const Text('Cặp đôi'), onPressed: () => preset(['love', 'today', 'utilities', 'quick'])),
          ]),
          ListTile(title: const Text('Kiểu hiển thị'), trailing: DropdownButton<String>(
            value: layout.compact ? 'compact' : layout.detailed ? 'detail' : 'normal',
            items: const [DropdownMenuItem(value: 'compact', child: Text('Thu gọn')), DropdownMenuItem(value: 'normal', child: Text('Tiêu chuẩn')), DropdownMenuItem(value: 'detail', child: Text('Chi tiết'))],
            onChanged: (v) { if (v != null) setState(() => layout = HomeLayout(order: layout.order, hidden: layout.hidden, compact: v == 'compact', detailed: v == 'detail', hideMoney: layout.hideMoney, recentCount: layout.recentCount)); },
          )),
          SwitchListTile(title: const Text('Ẩn số tiền trên trang chủ'), subtitle: const Text('Không phải khóa bảo mật'), value: layout.hideMoney, onChanged: (v) => setState(() => layout = HomeLayout(order: layout.order, hidden: layout.hidden, compact: layout.compact, detailed: layout.detailed, hideMoney: v, recentCount: layout.recentCount))),
          ListTile(title: const Text('Giao dịch gần đây'), trailing: DropdownButton<int>(
            value: layout.recentCount,
            items: [for (final n in [3, 6, 10]) DropdownMenuItem(value: n, child: Text('$n'))],
            onChanged: (n) { if (n != null) setState(() => layout = HomeLayout(order: layout.order, hidden: layout.hidden, compact: layout.compact, detailed: layout.detailed, hideMoney: layout.hideMoney, recentCount: n)); },
          )),
          const Divider(),
          const Text('Kéo thả để sắp xếp. Bật hoặc tắt từng khối.'),
        ]),
        onReorder: (oldIndex, newIndex) => setState(() {
          if (newIndex > oldIndex) newIndex--;
          layout.order.insert(newIndex, layout.order.removeAt(oldIndex));
        }),
        children: [
          for (final (i, id) in layout.order.indexed)
            ListTile(
              key: ValueKey(id),
              leading: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle)),
              title: Text(HomeLayout.labels[id]!),
              trailing: Switch(value: !layout.hidden.contains(id), onChanged: (v) => setState(() {
                if (v) { layout.hidden.remove(id); } else { layout.hidden.add(id); }
              })),
            ),
        ],
        footer: TextButton.icon(onPressed: () => setState(() => layout = HomeLayout.defaults()), icon: const Icon(Icons.restart_alt), label: const Text('Khôi phục mặc định')),
      ),
      bottomNavigationBar: SafeArea(child: Padding(
        padding: const EdgeInsets.all(16),
        child: FilledButton(onPressed: () {
          layout.save(ref.read(storeProvider));
          setState(() => saved = true);
          WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) Navigator.of(context).pop(); });
        }, child: const Text('Lưu cấu hình')),
      )),
    ));
  }
}
