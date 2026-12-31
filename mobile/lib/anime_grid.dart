import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'anime_library.dart';
import 'anilibria.dart';
import 'style.dart';

class AnimePoster extends StatelessWidget {
  final AnimeSummary info;
  final Uint8List? bytes;
  final bool network;
  const AnimePoster(this.info, {this.bytes, this.network = true, super.key});
  @override
  Widget build(BuildContext context) {
    const placeholder = ColoredBox(
      color: softPanel,
      child: Center(child: Icon(Icons.movie_outlined, size: 38, color: accent)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(15),
      child: bytes != null
          ? Image.memory(
              bytes!,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => placeholder,
            )
          : !network || info.poster == null
          ? placeholder
          : Image.network(
              info.poster!.toString(),
              headers: {'Referer': '${info.page.origin}/'},
              cacheWidth: 340,
              fit: BoxFit.cover,
              excludeFromSemantics: true,
              alignment: Alignment.topCenter,
              frameBuilder: (_, image, frame, _) =>
                  frame == null ? placeholder : image,
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
  }
}

class AnimeGrid extends StatelessWidget {
  final AnimeLibrary library;
  final List<AnimeSummary> cards;
  final bool online;
  final ValueChanged<AnimeSummary>? open;

  const AnimeGrid(
    this.library,
    this.cards, {
    required this.open,
    this.online = false,
    super.key,
  });

  Widget poster(AnimeSummary info, int index, {required bool compact}) {
    final item = library.items[info.key];
    final data = item?.release;
    final seen = data == null ? 0 : library.watched(data);
    final fresh = library.subscriptions[info.key]?.fresh.length ?? 0;
    return Reveal(
      order: index < 5 ? index : 0,
      key: ValueKey(info.key),
      child: InkWell(
        borderRadius: radius,
        onTap: open == null ? null : () => open!(info),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: .71,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  AnimePoster(info, bytes: item?.cover, network: online),
                  if (fresh > 0)
                    Positioned(
                      top: 10,
                      left: 8,
                      child: ReleaseBadge(fresh, 'Новых серий'),
                    ),
                  if (data != null || info.published != null)
                    Positioned(
                      left: 8,
                      right: 8,
                      bottom: 8,
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: const Color(0xeb17181f),
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 5,
                              ),
                              child: Text(
                                data != null
                                    ? '$seen / ${data.episodes.length}'
                                    : '${info.published}${info.planned == null ? " сер." : " из ${info.planned}"}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Tooltip(
              message: info.title,
              excludeFromSemantics: true,
              child: Text(
                info.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  height: 1.23,
                  fontSize: 15,
                ),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              !online
                  ? '${info.source.label}${data != null && library.caughtUp(data)
                        ? " · Ждём"
                        : !compact && info.year.isNotEmpty
                        ? " · ${info.year}"
                        : ""}'
                  : info.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, box) {
      final columns = (box.crossAxisExtent / 155).floor().clamp(2, 5);
      final width = (box.crossAxisExtent - (columns - 1) * 14) / columns;
      return SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: 16,
          crossAxisSpacing: 14,
          mainAxisExtent:
              width / .71 + MediaQuery.textScalerOf(context).scale(15) * 4 + 16,
        ),
        itemCount: cards.length,
        itemBuilder: (_, i) => poster(
          cards[i],
          i,
          compact: width < MediaQuery.textScalerOf(context).scale(125),
        ),
      );
    },
  );
}
