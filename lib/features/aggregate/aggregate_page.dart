import 'package:fluent_ui/fluent_ui.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_state.dart';
import '../../app/services.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import '../../data/emby/models.dart';
import '../search/search_view.dart';

/// "聚合视界": cross-server search page reachable from the server list / switcher.
class AggregatePage extends StatelessWidget {
  const AggregatePage({required this.app, required this.svc, this.initialQuery, super.key});
  final AppState app;
  final Services svc;
  final String? initialQuery;

  @override
  Widget build(BuildContext context) {
    final n = app.servers.servers.where((s) => s.isLoggedIn).length;
    return Padding(
      padding: const EdgeInsets.only(top: Tv.safeV),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Tv.safeH),
            child: Row(
              children: [
                Text('聚合视界', style: context.type.titleLarge),
                const SizedBox(width: 12),
                Text('在 $n 个已登录服务器中搜索', style: context.type.caption),
                const Spacer(),
                TvButton(autofocus: n == 0, label: '返回服务器列表页', compact: true, onPressed: () => context.go('/servers')),
              ],
            ),
          ),
          Expanded(
            child: n == 0
                ? const StateView(empty: '还没有已登录的服务器')
                : SearchView(app: app, svc: svc, aggregate: true, initialQuery: initialQuery, onOpen: (MediaItem i) => context.push('/detail/${i.id}')),
          ),
        ],
      ),
    );
  }
}
