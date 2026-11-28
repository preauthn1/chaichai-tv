import 'package:android_tv_text_field/native_textfield_tv.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pad/pad.dart';
import 'package:tv_textfield/tv_textfield.dart';

import '../theme.dart';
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
  DateTime? _downAt;

  KeyEventResult _handle(FocusNode n, KeyEvent e) {
    final r = widget.onKey?.call(n, e);
    if (r != null && r != KeyEventResult.ignored) return r;
    final k = e.logicalKey;
    final activate = k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter || k == LogicalKeyboardKey.gameButtonA;
    if (!activate) return KeyEventResult.ignored;
    if (e is KeyDownEvent) {
      _downAt = DateTime.now();
      return KeyEventResult.handled;
    }
    if (e is KeyRepeatEvent) return KeyEventResult.handled;
    if (e is KeyUpEvent) {
      // Only a press that started here counts. When OK opens a dialog or page on key-down,
      // its key-up lands on the new autofocused control; acting on it would pick that
      // control at once and close the dialog again ("flashes and disappears").
      if (_downAt == null) return KeyEventResult.ignored;
      final held = _downAt == null ? Duration.zero : DateTime.now().difference(_downAt!);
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
        onKeyEvent: _handle,
        onFocusChange: (f) {
          if (!f) _downAt = null;
          setState(() => _focused = f);
          widget.onFocus?.call(f);
          if (f && widget.ensureVisible) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) ensureVisibleSafely(context, alignment: widget.visibleAlignment);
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
        ensureVisible: false,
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
                  Text(
                    label,
                    style: context.type.bodyStrong?.copyWith(color: fg, fontSize: compact ? 14 : 16),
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
    return CachedNetworkImage(
      imageUrl: url!,
      httpHeaders: headers,
      fit: fit,
      alignment: alignment,
      fadeInDuration: const Duration(milliseconds: 160),
      placeholder: (_, _) => ph,
      errorWidget: (_, _, _) => ph,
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
        Expanded(child: Text(title, style: context.type.subtitle)),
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
            child: Text(error ?? empty ?? '', textAlign: TextAlign.center, style: context.type.body, maxLines: 4, overflow: TextOverflow.ellipsis),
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

/// Text input that stays usable with a remote: tv_textfield by default (focus passes
/// through until Select), or android_tv_text_field's native EditText on request.
class TvField extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final p = context.pal;
    final style = context.type.body;
    final Widget input;
    if (defaultTargetPlatform != TargetPlatform.android) {
      input = TextBox(
        controller: controller,
        focusNode: focusNode,
        autofocus: autofocus,
        placeholder: placeholder,
        maxLines: secret ? 1 : lines,
        minLines: secret ? 1 : lines,
        obscureText: secret,
        style: style,
        keyboardType: keyboardType,
        onSubmitted: onSubmitted,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      );
    } else if (nativeInput) {
      input = SizedBox(
        height: lines * 26.0 + 26,
        child: NativeTextField(
          controller: controller,
          focusNode: focusNode,
          hint: placeholder ?? label,
          maxLines: secret ? 1 : lines,
          obscureText: secret,
          backgroundColor: p.surfaceRaised,
          textColor: p.text,
          onSubmitted: onSubmitted,
        ),
      );
    } else {
      input = MaterialInputScope(
        palette: p,
        child: TvTextField(
          controller: controller,
          focusNode: focusNode,
          autofocus: autofocus,
          maxLines: secret ? 1 : lines,
          minLines: secret ? 1 : lines,
          obscureText: secret,
          style: style,
          keyboardType: keyboardType,
          onSubmitted: onSubmitted,
          decoration: tvInputDecoration(p, placeholder),
          focusDecoration: tvFocusDecoration(p),
          implementation: TvTextFieldImplementation.flutter,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: context.type.bodyStrong),
        const SizedBox(height: 6),
        input,
        if (helper != null) PadTop(6, child: Text(helper!, style: context.type.caption)),
      ],
    );
  }
}

/// Root-navigator dialog so the barrier covers the whole shell.
Future<T?> showTvDialog<T>(BuildContext context, {required String title, Widget? content, required List<Widget> Function(BuildContext) actions, double maxWidth = 620}) => showDialog<T>(
  context: context,
  useRootNavigator: true,
  barrierDismissible: true,
  builder: (ctx) => ContentDialog(
    constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: 480),
    title: Text(title),
    content: content == null ? null : SingleChildScrollView(child: content),
    actions: actions(ctx),
  ),
);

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
Future<T?> pickTv<T>(BuildContext context, {required String title, required List<(T, String, String?)> options, T? selected}) => showGeneralDialog<T>(
  context: context,
  useRootNavigator: true,
  barrierDismissible: true,
  barrierLabel: title,
  barrierColor: const Color(0x99000000),
  pageBuilder: (ctx, _, _) {
    final p = PaletteScope.of(context).palette;
    return PaletteScope(
      palette: p,
      cardLevel: PaletteScope.of(context).cardLevel,
      focusBorder: true,
      child: Align(
        alignment: Alignment.centerRight,
        child: Container(
          width: 360,
          height: double.infinity,
          color: p.surface,
          padding: const EdgeInsets.fromLTRB(Tv.gapLarge, Tv.safeV, Tv.gapLarge, Tv.gap),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: FluentTheme.of(ctx).typography.subtitle),
              const SizedBox(height: Tv.gap),
              Expanded(
                child: ListView(
                  children: [
                    for (var i = 0; i < options.length; i++)
                      PadBottom(
                        6,
                        child: TvFocusable(
                          autofocus: options[i].$1 == selected || (selected == null && i == 0),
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
                                    children: [
                                      Text(
                                        options[i].$2,
                                        style: FluentTheme.of(c).typography.bodyStrong?.copyWith(color: f ? p.onAccent : p.text),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      if (options[i].$3 != null)
                                        Text(
                                          options[i].$3!,
                                          style: FluentTheme.of(c).typography.caption?.copyWith(color: f ? p.onAccent : p.textSecondary),
                                          maxLines: 2,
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
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  },
);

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
