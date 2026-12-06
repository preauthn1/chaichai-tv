import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:android_tv_text_field/native_textfield_tv.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pad/pad.dart';
import 'package:tv_textfield/tv_textfield.dart';

import '../theme.dart';
import '../redaction.dart';
import 'material_bridge.dart';

/// Keeps the focused widget fully visible inside its nearest scrollable.
void ensureVisibleSafely(BuildContext context, {double alignment = 0.5, Duration duration = const Duration(milliseconds: 180)}) {
  if (!context.mounted) return;
  final ro = context.findRenderObject();
  if (ro is! RenderBox || !ro.attached || !ro.hasSize) return;
  Scrollable.ensureVisible(context, alignment: alignment, duration: duration, curve: Curves.easeOutCubic, alignmentPolicy: ScrollPositionAlignmentPolicy.explicit);
}

/// Single focus stop with TV focus visuals (scale + ring) and Select/Enter activation.
class TvFocusable extends StatefulWidget {
  const TvFocusable({
    required this.builder,
    this.onPressed,
    this.onLongPress,
    this.onFocus,
    this.autofocus = false,
    this.focusNode,
    this.scale = 1.06,
    this.radius = Tv.radius,
    this.ensureVisible = true,
    this.visibleAlignment = 0.5,
    this.semanticLabel,
    this.onKey,
    super.key,
  });

  final Widget Function(BuildContext context, bool focused) builder;
  final VoidCallback? onPressed, onLongPress;
  final ValueChanged<bool>? onFocus;
  final bool autofocus, ensureVisible;
  final FocusNode? focusNode;
  final double scale, radius, visibleAlignment;
  final String? semanticLabel;
  final KeyEventResult Function(FocusNode, KeyEvent)? onKey;

  @override
  State<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends State<TvFocusable> {
  bool _focused = false;
  Duration? _downAt;
  LogicalKeyboardKey? _pressedKey;

  KeyEventResult _handle(FocusNode n, KeyEvent e) {
    final r = widget.onKey?.call(n, e);
    if (r != null && r != KeyEventResult.ignored) return r;
    final k = e.logicalKey;
    final activate = k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter || k == LogicalKeyboardKey.gameButtonA;
    if (!activate) return KeyEventResult.ignored;
    if (e is KeyDownEvent) {
      _pressedKey ??= k;
      if (_pressedKey == k) _downAt = e.timeStamp;
      return KeyEventResult.handled;
    }
    if (e is KeyRepeatEvent) return KeyEventResult.handled;
    if (e is KeyUpEvent) {
      // Only a press that started here counts. When OK opens a dialog or page on key-down,
      // its key-up lands on the new autofocused control; acting on it would pick that
      // control at once and close the dialog again ("flashes and disappears").
      if (_downAt == null || k != _pressedKey) return KeyEventResult.handled;
      final held = e.timeStamp - _downAt!;
      _pressedKey = null;
      _downAt = null;
      if (held > const Duration(milliseconds: 600) && widget.onLongPress != null) {
        widget.onLongPress!();
      } else {
        widget.onPressed?.call();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final ring = PaletteScope.of(context).focusBorder;
    return Semantics(
      button: widget.onPressed != null,
      label: widget.semanticLabel,
      child: Focus(
        autofocus: widget.autofocus,
        focusNode: widget.focusNode,
        canRequestFocus: widget.onPressed != null || widget.onKey != null || widget.onLongPress != null,
        descendantsAreFocusable: false,
        onKeyEvent: _handle,
        onFocusChange: (f) {
          if (!f) {
            _downAt = null;
            _pressedKey = null;
          }
          setState(() => _focused = f);
          widget.onFocus?.call(f);
          if (f && widget.ensureVisible) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _focused) ensureVisibleSafely(context, alignment: widget.visibleAlignment);
            });
          }
        },
        child: GestureDetector(
          onTap: widget.onPressed,
          onLongPress: widget.onLongPress,
          child: AnimatedScale(
            scale: _focused ? widget.scale : 1,
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOut,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              foregroundDecoration: _focused && ring
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(widget.radius),
                      border: Border.all(color: p.focus, width: 3),
                    )
                  : null,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(widget.radius),
                boxShadow: _focused ? [BoxShadow(color: p.accent.withValues(alpha: .35), blurRadius: 18, spreadRadius: 1)] : null,
              ),
              child: widget.builder(context, _focused),
            ),
          ),
        ),
      ),
    );
  }
}

/// Pill/flat button sized for TV.
class TvButton extends StatelessWidget {
  const TvButton({required this.label, this.icon, this.onPressed, this.primary = false, this.autofocus = false, this.focusNode, this.compact = false, this.danger = false, super.key});
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary, autofocus, compact, danger;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final enabled = onPressed != null;
    return Opacity(
      opacity: enabled ? 1 : .45,
      child: TvFocusable(
        autofocus: autofocus,
        focusNode: focusNode,
        onPressed: onPressed,
        scale: 1.05,
        radius: 999,
        semanticLabel: label,
        builder: (context, f) {
          final bg = f ? (danger ? Palette.danger : p.accent) : (primary ? p.accent.withValues(alpha: .9) : p.surfaceRaised);
          final fg = f || primary ? p.onAccent : p.text;
          return Container(
            padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 20, vertical: compact ? 7 : 10),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null)
                  PadRight(
                    label.isEmpty ? 0 : 8,
                    child: Icon(icon, size: compact ? 16 : 18, color: fg),
                  ),
                if (label.isNotEmpty)
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.type.bodyStrong?.copyWith(color: fg, fontSize: compact ? 14 : 16),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Network image with a neutral placeholder and no layout jumps.
class NetImage extends StatelessWidget {
  const NetImage(this.url, {this.headers, this.fit = BoxFit.cover, this.placeholder, this.alignment = Alignment.center, super.key});
  final String? url;
  final Map<String, String>? headers;
  final BoxFit fit;
  final Widget? placeholder;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final ph = placeholder ?? ColoredBox(color: context.pal.surfaceRaised);
    if (url == null || url!.isEmpty) return ph;
    return LayoutBuilder(
      builder: (context, box) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        // Decode to the immutable layout size, never the CDN original. Animated focus scale is
        // applied after layout, so these keys remain stable while navigating.
        final width = ((box.hasBoundedWidth ? box.maxWidth : 320) * dpr).ceil().clamp(1, 1600);
        final height = ((box.hasBoundedHeight ? box.maxHeight : (box.hasBoundedWidth ? box.maxWidth : 320)) * dpr).ceil().clamp(1, 1600);
        return CachedNetworkImage(
          memCacheWidth: width,
          memCacheHeight: height,
          imageUrl: url!,
          cacheKey: headers == null || headers!.isEmpty ? null : sha256.convert(utf8.encode('${headers!}|$url')).toString(),
          httpHeaders: headers,
          fit: fit,
          alignment: alignment,
          fadeInDuration: const Duration(milliseconds: 160),
          placeholder: (_, _) => ph,
          errorWidget: (_, _, _) => ph,
        );
      },
    );
  }
}

/// Section heading used above rows.
class RowHeader extends StatelessWidget {
  const RowHeader(this.title, {this.trailing, super.key});
  final String title;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Tv.safeH, Tv.gap, Tv.safeH, Tv.gapSmall),
    child: Row(
      children: [
        Expanded(
          child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.subtitle),
        ),
        ?trailing,
      ],
    ),
  );
}

/// Horizontally scrolling row of focusable items with per-row focus memory.
class TvRow extends StatefulWidget {
  const TvRow({required this.itemCount, required this.itemBuilder, required this.height, this.spacing = 14, super.key});
  final int itemCount;
  final Widget Function(BuildContext, int) itemBuilder;
  final double height, spacing;
  @override
  State<TvRow> createState() => _TvRowState();
}

class _TvRowState extends State<TvRow> {
  final _ctrl = ScrollController();
  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: widget.height,
    child: FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: ListView.separated(
        controller: _ctrl,
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        padding: const EdgeInsets.symmetric(horizontal: Tv.safeH, vertical: 10),
        itemCount: widget.itemCount,
        separatorBuilder: (_, _) => SizedBox(width: widget.spacing),
        itemBuilder: widget.itemBuilder,
      ),
    ),
  );
}

/// Loading / empty / error placeholder with retry.
class StateView extends StatelessWidget {
  const StateView({this.loading = false, this.error, this.empty, this.onRetry, super.key});
  final bool loading;
  final String? error, empty;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: ProgressRing());
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(error != null ? FluentIcons.error_badge : FluentIcons.info, size: 40, color: error != null ? Palette.danger : context.pal.textSecondary),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Text(error == null ? empty ?? '' : redactCredentials(error!), textAlign: TextAlign.center, style: context.type.body, maxLines: 4, overflow: TextOverflow.ellipsis),
          ),
          if (onRetry != null)
            PadTop(
              16,
              child: TvButton(label: '重试', icon: FluentIcons.refresh, onPressed: onRetry, autofocus: true),
            ),
        ],
      ),
    );
  }
}

/// Keep IME targets out of traversal until the remote completes an OK press.
class TvField extends StatefulWidget {
  const TvField({
    required this.label,
    required this.controller,
    this.nativeInput = false,
    this.placeholder,
    this.helper,
    this.secret = false,
    this.lines = 1,
    this.focusNode,
    this.keyboardType,
    this.onSubmitted,
    this.autofocus = false,
    super.key,
  });

  final String label;
  final NativeTextFieldController controller;
  final bool nativeInput, secret, autofocus;
  final String? placeholder, helper;
  final int lines;
  final FocusNode? focusNode;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onSubmitted;

  @override
  State<TvField> createState() => _TvFieldState();
}

class _TvFieldState extends State<TvField> {
  final _display = FocusNode();
  final _editor = FocusNode();
  bool _editing = false;

  @override
  void dispose() {
    _display.dispose();
    _editor.dispose();
    super.dispose();
  }

  void _finish() {
    if (!_editing || !mounted) return;
    setState(() => _editing = false);
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) (widget.focusNode ?? _display).requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final style = context.type.body;
    final lines = widget.secret ? 1 : widget.lines;
    void submit(String text) {
      _finish();
      widget.onSubmitted?.call(text);
    }

    Widget input;
    if (!_editing) {
      input = TvFocusable(
        autofocus: widget.autofocus,
        focusNode: widget.focusNode ?? _display,
        scale: 1,
        onPressed: () => setState(() => _editing = true),
        builder: (c, focused) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: p.surfaceRaised,
            borderRadius: BorderRadius.circular(Tv.radius - 2),
            border: Border.all(color: focused ? p.focus : p.stroke),
          ),
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: widget.controller,
            builder: (c, value, _) {
              final text = value.text.isEmpty
                  ? (widget.placeholder ?? '')
                  : widget.secret
                  ? '••••••'
                  : value.text;
              return Text(text, style: style, maxLines: lines, overflow: TextOverflow.ellipsis);
            },
          ),
        ),
      );
    } else {
      final native = widget.nativeInput && defaultTargetPlatform == TargetPlatform.android;
      input = native
          ? MaterialInputScope(
              palette: p,
              child: TvTextField(
                implementation: TvTextFieldImplementation.native,
                controller: widget.controller,
                focusNode: _editor,
                autofocus: true,
                maxLines: lines,
                minLines: lines,
                obscureText: widget.secret,
                style: style,
                keyboardType: widget.keyboardType,
                textInputAction: lines == 1 ? TextInputAction.done : TextInputAction.newline,
                onSubmitted: submit,
                decoration: tvInputDecoration(p, widget.placeholder),
                focusDecoration: tvFocusDecoration(p),
              ),
            )
          : TextBox(
              controller: widget.controller,
              focusNode: _editor,
              autofocus: true,
              placeholder: widget.placeholder,
              maxLines: lines,
              minLines: lines,
              obscureText: widget.secret,
              style: style,
              keyboardType: widget.keyboardType,
              textInputAction: lines == 1 ? TextInputAction.done : TextInputAction.newline,
              onSubmitted: submit,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            );
      input = PopScope<Object?>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && ModalRoute.of(context)?.isCurrent == true) _finish();
        },
        child: Focus(
          canRequestFocus: false,
          onFocusChange: (focused) {
            if (!focused && mounted && _editing) setState(() => _editing = false);
          },
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent && (event.logicalKey == LogicalKeyboardKey.escape || event.logicalKey == LogicalKeyboardKey.goBack)) {
              _finish();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: input,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.label, style: context.type.bodyStrong),
        const SizedBox(height: 6),
        input,
        if (widget.helper != null) PadTop(6, child: Text(widget.helper!, style: context.type.caption)),
      ],
    );
  }
}

/// Root-navigator dialog so the barrier covers the whole shell.
Future<T?> showTvDialog<T>(
  BuildContext context, {
  required String title,
  Widget? content,
  required List<Widget> Function(BuildContext) actions,
  double maxWidth = 620,
  bool readOnlyBody = false,
}) async {
  ModalRoute<dynamic>? route;
  final result = await showDialog<T>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    builder: (ctx) {
      route = ModalRoute.of(ctx);
      return ContentDialog(
        constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: 480),
        title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: content == null
            ? null
            : readOnlyBody || content is Text
            ? TvScrollableBody(child: content)
            : SingleChildScrollView(child: content),
        actions: actions(ctx),
      );
    },
  );
  await route?.completed;
  return result;
}

Future<bool> confirmTv(BuildContext context, String title, String message, {String ok = '确定', bool danger = false}) async =>
    await showTvDialog<bool>(
      context,
      title: title,
      content: Text(message),
      actions: (c) => [
        TvButton(label: ok, primary: !danger, danger: danger, onPressed: () => Navigator.of(c).pop(true)),
        TvButton(label: '取消', autofocus: true, onPressed: () => Navigator.of(c).pop(false)),
      ],
    ) ==
    true;

/// Vertical list of options rendered as a side sheet (player menus, pickers).
Future<T?> pickTv<T>(BuildContext context, {required String title, required List<(T, String, String?)> options, T? selected}) async {
  if (options.isEmpty) {
    await showTvDialog(
      context,
      title: title,
      content: const Text('暂无可选项'),
      actions: (c) => [TvButton(label: '返回', autofocus: true, onPressed: () => Navigator.pop(c))],
    );
    return null;
  }
  final match = options.indexWhere((o) => o.$1 == selected);
  final initial = match < 0 ? 0 : match;
  final extent = options.any((o) => o.$3 != null) ? 82.0 : 58.0;
  final scroll = ScrollController(initialScrollOffset: initial * extent);
  ModalRoute<dynamic>? route;
  final result = await showGeneralDialog<T>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: title,
    barrierColor: const Color(0x99000000),
    pageBuilder: (ctx, _, _) {
      route = ModalRoute.of(ctx);
      final p = PaletteScope.of(ctx).palette;
      return PaletteScope(
        palette: p,
        cardLevel: PaletteScope.of(ctx).cardLevel,
        focusBorder: true,
        child: Align(
          alignment: Alignment.centerRight,
          child: Container(
            width: 360,
            height: double.infinity,
            color: p.surface,
            padding: EdgeInsets.fromLTRB(Tv.gapLarge, Tv.overscan(ctx).top, Tv.overscan(ctx).right, Tv.overscan(ctx).bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: FluentTheme.of(ctx).typography.subtitle),
                const SizedBox(height: Tv.gap),
                Expanded(
                  child: ListView.builder(
                    controller: scroll,
                    itemExtent: extent,
                    itemCount: options.length,
                    itemBuilder: (_, i) => PadBottom(
                      6,
                      child: TvFocusable(
                        autofocus: i == initial,
                        scale: 1.02,
                        onPressed: () => Navigator.of(ctx).pop(options[i].$1),
                        builder: (c, f) => Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(color: f ? p.accent : (options[i].$1 == selected ? p.surfaceRaised : null), borderRadius: BorderRadius.circular(Tv.radius)),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      options[i].$2,
                                      style: FluentTheme.of(c).typography.bodyStrong?.copyWith(color: f ? p.onAccent : p.text),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    if (options[i].$3 != null)
                                      Text(
                                        options[i].$3!,
                                        style: FluentTheme.of(c).typography.caption?.copyWith(color: f ? p.onAccent : p.textSecondary),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                  ],
                                ),
                              ),
                              if (options[i].$1 == selected) Icon(FluentIcons.check_mark, size: 16, color: f ? p.onAccent : p.accent),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
  await route?.completed;
  scroll.dispose();
  return result;
}

String formatDuration(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

String formatRuntime(Duration d) {
  if (d.inMinutes <= 0) return '';
  final h = d.inHours, m = d.inMinutes % 60;
  return h > 0 ? '$h小时$m分钟' : '$m分钟';
}

String formatBytes(int? b) {
  if (b == null || b <= 0) return '大小未知';
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = b.toDouble();
  var i = 0;
  while (v >= 1024 && i < u.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(i >= 3 ? 2 : 0)} ${u[i]}';
}

String formatBitrate(int? b) {
  if (b == null || b <= 0) return '';
  return b >= 1000000 ? '${(b / 1000000).toStringAsFixed(1)} Mbps' : '${b ~/ 1000} Kbps';
}

class TvScrollableBody extends StatefulWidget {
  const TvScrollableBody({required this.child, super.key});
  final Widget child;
  @override
  State<TvScrollableBody> createState() => _TvScrollableBodyState();
}

class _TvScrollableBodyState extends State<TvScrollableBody> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return TvFocusable(
      scale: 1,
      onKey: (n, e) {
        if (e is KeyUpEvent || !_scroll.hasClients) return KeyEventResult.ignored;
        final k = e.logicalKey;
        final d = k == LogicalKeyboardKey.arrowDown ? 60.0 : (k == LogicalKeyboardKey.arrowUp ? -60.0 : 0.0);
        if (d == 0) return KeyEventResult.ignored;
        final t = (_scroll.offset + d).clamp(0.0, _scroll.position.maxScrollExtent);
        if (t == _scroll.offset) return KeyEventResult.ignored;
        _scroll.jumpTo(t);
        return KeyEventResult.handled;
      },
      builder: (c, f) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: p.bg,
          borderRadius: BorderRadius.circular(Tv.radius - 2),
          border: Border.all(color: f ? p.focus : p.stroke, width: f ? 2 : 1),
        ),
        child: SingleChildScrollView(controller: _scroll, child: widget.child),
      ),
    );
  }
}
