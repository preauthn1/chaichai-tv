import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

/// Mirrors HomePage: a root page with its own BackButtonListener that asks "exit?".
class _Home extends StatefulWidget {
  const _Home(this.onAsk);
  final VoidCallback onAsk;
  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  @override
  Widget build(BuildContext context) => BackButtonListener(
    onBackButtonPressed: () async {
      if (ModalRoute.of(context)?.isCurrent == false) return false;
      widget.onAsk();
      return true;
    },
    child: const Text('home'),
  );
}

void main() {
  testWidgets('back on a page pushed over home pops it instead of the exit prompt', (t) async {
    var asked = 0;
    final router = GoRouter(
      initialLocation: '/home',
      routes: [
        ShellRoute(
          builder: (c, s, child) => child,
          routes: [
            GoRoute(path: '/home', builder: (c, s) => _Home(() => asked++)),
            GoRoute(path: '/library/:id', builder: (c, s) => const Text('library')),
          ],
        ),
      ],
    );
    await t.pumpWidget(FluentApp.router(routerConfig: router));
    router.push('/library/1');
    await t.pumpAndSettle();
    expect(find.text('library'), findsOneWidget);

    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(asked, 0);
    expect(find.text('home'), findsOneWidget);

    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(asked, 1);
  });
}
