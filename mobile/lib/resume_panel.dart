import 'package:material_ui/material_ui.dart';

import 'style.dart';

typedef ResumeInfo = ({
  Widget cover,
  String title,
  String source,
  String position,
  double? progress,
});

/// A one-tap resume action and a separate shortcut to the other unfinished titles.
class ResumePanel<T extends Object> extends StatelessWidget {
  final List<T> items;
  final String action;
  final String historyTitle;
  final ResumeInfo Function(T) describe;
  final void Function(T) onResume;

  const ResumePanel({
    required this.items,
    required this.action,
    required this.historyTitle,
    required this.describe,
    required this.onResume,
    super.key,
  });

  Future<void> _history(BuildContext context) async {
    final selected = await showModalBottomSheet<T>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .74,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Text(
                  historyTitle,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 21,
                  ),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 12),
                  itemCount: items.length,
                  itemBuilder: (_, i) => _ResumeRow(
                    info: describe(items[i]),
                    onTap: () => Navigator.pop(context, items[i]),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (context.mounted && selected != null) onResume(selected);
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Material(
      clipBehavior: Clip.antiAlias,
      color: const Color(0xff242033),
      borderRadius: radius,
      child: LayoutBuilder(
        builder: (context, box) {
          final scaler = MediaQuery.textScalerOf(context);
          final compact = box.maxWidth < scaler.scale(330);
          final pair = items.length > 1 && box.maxWidth >= scaler.scale(640);
          const separator = SizedBox(
            height: 52,
            child: VerticalDivider(width: 1),
          );
          return Row(
            children: [
              for (var i = 0; i < (pair ? 2 : 1); i++) ...[
                if (i > 0) separator,
                Expanded(
                  child: _ResumeRow(
                    info: describe(items[i]),
                    action: i == 0 ? action : historyTitle,
                    onTap: () => onResume(items[i]),
                  ),
                ),
              ],
              if (items.length > 1) ...[
                separator,
                Tooltip(
                  message: '$historyTitle · ${items.length}',
                  child: InkWell(
                    onTap: () => _history(context),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: compact ? 14 : 12,
                        vertical: 20,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Badge.count(
                            count: items.length,
                            backgroundColor: accent,
                            textColor: ink,
                            child: const Icon(
                              Icons.history_rounded,
                              color: accent,
                            ),
                          ),
                          if (!compact) ...[
                            const SizedBox(height: 5),
                            const Text(
                              'История',
                              style: TextStyle(
                                color: accent,
                                fontWeight: FontWeight.w600,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ResumeRow extends StatelessWidget {
  final ResumeInfo info;
  final String? action;
  final VoidCallback onTap;
  const _ResumeRow({required this.info, required this.onTap, this.action});

  @override
  Widget build(BuildContext context) {
    final main = action != null;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: main ? 12 : 20, vertical: 12),
        child: Row(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                SizedBox(width: 60, height: 84, child: info.cover),
                Positioned(
                  right: -3,
                  bottom: -3,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: main ? const Color(0xff242033) : panel,
                        width: 2,
                      ),
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: ink,
                      size: 24,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    action ?? info.source,
                    style: const TextStyle(
                      fontSize: 12,
                      color: accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    info.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 17,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 5),
                  LayoutBuilder(
                    builder: (context, box) {
                      final short =
                          box.maxWidth <
                          MediaQuery.textScalerOf(context).scale(150);
                      return Text(
                        short
                            ? info.position.replaceFirst(' · ', '\n')
                            : info.position,
                        semanticsLabel: info.position,
                        style: const TextStyle(fontSize: 12, color: muted),
                      );
                    },
                  ),
                  if (info.progress case final value?) ...[
                    const SizedBox(height: 8),
                    AnimatedMeter(value),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
