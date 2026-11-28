import 'package:canvas_danmaku/canvas_danmaku.dart' as cd;
import 'package:flutter/widgets.dart';

import '../../data/danmaku/danmaku_api.dart';
import '../../data/store/settings.dart';

/// Feeds time-sorted comments into canvas_danmaku as playback advances and keeps
/// the overlay in sync with pause, seek and speed.
class DanmakuDriver {
  List<DanmakuComment> _all = const [];
  cd.DanmakuController? controller;
  int _cursor = 0;
  double _lastPos = -1;
  double offset = 0; // seconds; positive = danmaku appears later
  bool enabled = true;

  void setComments(List<DanmakuComment> c) {
    _all = c;
    reset();
  }

  int get count => _all.length;

  void reset() {
    _cursor = 0;
    _lastPos = -1;
    controller?.clear();
  }

  int _seekIndex(double t) {
    var lo = 0, hi = _all.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_all[mid].time < t) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// Called ~every 100ms with the playback position in seconds.
  void tick(double pos, {required bool playing}) {
    final c = controller;
    if (c == null || !enabled || _all.isEmpty) return;
    final t = pos - offset;
    if (_lastPos < 0 || t < _lastPos - 0.5 || t > _lastPos + 3) {
      // Seek: jump the cursor and drop on-screen items.
      c.clear();
      _cursor = _seekIndex(t);
    }
    _lastPos = t;
    if (!playing) {
      if (c.running) c.pause();
      return;
    }
    if (!c.running) c.resume();
    var emitted = 0;
    while (_cursor < _all.length && _all[_cursor].time <= t) {
      final d = _all[_cursor++];
      if (t - d.time > 1.5) continue; // too late to show
      if (emitted++ > 60) break; // burst guard
      c.addDanmaku(
        cd.DanmakuContentItem(
          d.text,
          color: d.color,
          type: switch (d.mode) {
            DanmakuMode.top => cd.DanmakuItemType.top,
            DanmakuMode.bottom => cd.DanmakuItemType.bottom,
            DanmakuMode.scroll => cd.DanmakuItemType.scroll,
          },
        ),
      );
    }
  }

  void pause() => controller?.pause();
}

cd.DanmakuOption danmakuOption(Settings s, {double speedFactor = 1}) => cd.DanmakuOption(
  fontSize: 22 * s.d('dm.size'),
  fontWeight: 5,
  area: s.d('dm.area'),
  duration: (10 / s.d('dm.speed') / speedFactor).clamp(2, 30),
  staticDuration: 5,
  opacity: s.d('dm.opacity') / 100,
  hideTop: !s.b('dm.top'),
  hideBottom: !s.b('dm.bottom'),
  hideScroll: !s.b('dm.scroll'),
  strokeWidth: 1.5,
  massiveMode: false,
  safeArea: true,
);

class DanmakuLayer extends StatefulWidget {
  const DanmakuLayer({required this.driver, required this.option, super.key});
  final DanmakuDriver driver;
  final cd.DanmakuOption option;
  @override
  State<DanmakuLayer> createState() => _DanmakuLayerState();
}

class _DanmakuLayerState extends State<DanmakuLayer> {
  @override
  void dispose() {
    widget.driver.controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: cd.DanmakuScreen<void>(createdController: (c) => widget.driver.controller = c, option: widget.option),
  );
}
