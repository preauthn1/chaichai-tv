import 'package:fluent_ui/fluent_ui.dart';
import 'package:pad/pad.dart';

import '../../app/app_state.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import '../../data/emby/emby_client.dart';
import '../../data/emby/models.dart';

enum CardShape { poster, landscape, square }

CardShape shapeFor(MediaItem i, {bool preferLandscape = false}) {
  if (preferLandscape || i.isEpisode || i.collectionType == 'livetv' || i.type == 'CollectionFolder' || i.type == 'UserView') {
    return CardShape.landscape;
  }
  if (i.isChannel || i.type == 'MusicAlbum' || i.type == 'Audio') return CardShape.square;
  return CardShape.poster;
}

Size cardSize(BuildContext context, CardShape s) {
  final w = Tv.posterWidth(PaletteScope.of(context).cardLevel);
  return switch (s) {
    CardShape.poster => Size(w, w * 1.5),
    CardShape.landscape => Size(w * 1.62, w * 1.62 * 9 / 16),
    CardShape.square => Size(w, w),
  };
}

/// Height of a row of cards including captions and focus scale headroom.
double rowHeight(BuildContext context, CardShape s, {bool caption = true}) => cardSize(context, s).height + (caption ? 50 : 8) + 22;

/// Poster/landscape card with title, subtitle, progress, played/unplayed badges and
/// optional server badge (aggregate view).
class MediaCard extends StatelessWidget {
  const MediaCard({
    required this.item,
    required this.client,
    this.shape,
    this.onPressed,
    this.onFocus,
    this.onLongPress,
    this.autofocus = false,
    this.focusNode,
    this.badge,
    this.caption = true,
    super.key,
  });

  final MediaItem item;
  final EmbyClient client;
  final CardShape? shape;
  final VoidCallback? onPressed, onLongPress;
  final ValueChanged<bool>? onFocus;
  final bool autofocus, caption;
  final FocusNode? focusNode;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final s = shape ?? shapeFor(item);
    final size = cardSize(context, s);
    final url = s == CardShape.landscape ? client.thumb(item, width: (size.width * 2.4).round()) : client.poster(item, width: (size.width * 2.4).round());
    final resolution = resolutionLabel(item.mediaSources.firstOrNull?.video, PaletteScope.of(context).resolutionStyle);
    final unplayed = item.userData?.unplayedItemCount;
    return SizedBox(
      width: size.width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          TvFocusable(
            autofocus: autofocus,
            focusNode: focusNode,
            onPressed: onPressed,
            onLongPress: onLongPress,
            onFocus: onFocus,
            semanticLabel: item.name,
            builder: (context, f) => ClipRRect(
              borderRadius: BorderRadius.circular(Tv.radius),
              child: SizedBox(
                width: size.width,
                height: size.height,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    NetImage(
                      url,
                      headers: client.mediaHeaders,
                      placeholder: _Placeholder(item: item),
                    ),
                    if (item.userData?.played == true)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: _Badge(icon: FluentIcons.check_mark, color: p.accent),
                      ),
                    if (unplayed != null && unplayed > 0 && item.isSeries)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: _Badge(text: '$unplayed', color: p.accent),
                      ),
                    if (badge != null)
                      Positioned(
                        top: 6,
                        left: 6,
                        child: _Badge(text: badge!, color: const Color(0xCC000000)),
                      ),
                    if (resolution.isNotEmpty)
                      Positioned(
                        bottom: 7,
                        right: 6,
                        child: _Badge(text: resolution, color: const Color(0xCC000000)),
                      ),
                    if (item.progress > 0.01 && item.progress < 0.98 && item.userData?.played != true)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          height: 4,
                          color: const Color(0x66000000),
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: item.progress,
                            child: Container(color: p.accent),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (caption)
            PadTop(
              8,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.cardTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.bodyStrong?.copyWith(fontSize: 14)),
                  if (item.cardSubtitle.isNotEmpty) Text(item.cardSubtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.caption?.copyWith(fontSize: 14)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({this.icon, this.text, required this.color});
  final IconData? icon;
  final String? text;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
    child: icon != null
        ? Icon(icon, size: 12, color: const Color(0xFFFFFFFF))
        : Text(
            text!,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Color(0xFFFFFFFF)),
          ),
  );
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.item});
  final MediaItem item;
  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Container(
      color: p.surfaceRaised,
      padding: const EdgeInsets.all(8),
      alignment: Alignment.center,
      child: Text(item.name, textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis, style: context.type.caption),
    );
  }
}

/// "更多内容" tile placed before a home row's first card.
class MoreTile extends StatelessWidget {
  const MoreTile({required this.shape, required this.onPressed, super.key});
  final CardShape shape;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final size = cardSize(context, shape);
    return SizedBox(
      width: 56,
      child: Column(
        children: [
          TvFocusable(
            onPressed: onPressed,
            semanticLabel: '更多内容',
            builder: (c, f) => Container(
              width: 56,
              height: size.height,
              decoration: BoxDecoration(color: f ? p.accent : p.surfaceRaised, borderRadius: BorderRadius.circular(Tv.radius)),
              alignment: Alignment.center,
              child: Text(
                '更\n多\n内\n容',
                textAlign: TextAlign.center,
                style: context.type.bodyStrong?.copyWith(color: f ? p.onAccent : p.text, height: 1.3),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Server avatar: custom icon URL or the first letter.
class ServerAvatar extends StatelessWidget {
  const ServerAvatar({required this.title, this.iconUrl, this.size = 56, super.key});
  final String title;
  final String? iconUrl;
  final double size;
  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final letter = title.isEmpty ? '?' : title.characters.first.toUpperCase();
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * .22),
      child: SizedBox(
        width: size,
        height: size,
        child: iconUrl != null && iconUrl!.isNotEmpty
            ? NetImage(iconUrl, fit: BoxFit.cover)
            : Container(
                color: p.accent.withValues(alpha: .85),
                alignment: Alignment.center,
                child: Text(
                  letter,
                  style: TextStyle(fontSize: size * .45, fontWeight: FontWeight.w800, color: p.onAccent),
                ),
              ),
      ),
    );
  }
}

String resolutionLabel(MediaStream? v, String style) {
  if (v == null || style == 'off') return '';
  final w = v.width ?? 0, h = v.height ?? 0;
  if (style == 'full' && w > 0) return '$w×$h';
  if (w >= 3800 || h >= 2100) return '4K';
  if (w >= 2500 || h >= 1400) return '2K';
  if (w >= 1900 || h >= 1000) return '1080P';
  if (w >= 1200 || h >= 700) return '720P';
  if (h > 0) return '${h}P';
  return '';
}
