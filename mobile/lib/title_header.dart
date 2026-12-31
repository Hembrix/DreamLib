import 'package:material_ui/material_ui.dart';

import 'style.dart';

/// Titles that do not fit alongside the cover get the full available width.
class TitleHeader extends StatelessWidget {
  final String title;
  final Widget cover;
  final Widget details;
  final Widget actions;
  const TitleHeader({
    required this.title,
    required this.cover,
    required this.details,
    required this.actions,
    super.key,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scaler = MediaQuery.textScalerOf(context);
      final wide = box.maxWidth >= 580;
      final gap = wide ? 24.0 : 16.0;
      final width = wide ? 174.0 : (box.maxWidth * .34).clamp(84.0, 126.0);
      final style = Theme.of(context).textTheme.titleLarge!.copyWith(
        fontSize: wide ? 28 : 21,
        height: 1.16,
        fontWeight: FontWeight.w800,
        letterSpacing: -.45,
      );
      final measure =
          TextPainter(
            text: TextSpan(text: title, style: style),
            maxLines: 4,
            textDirection: Directionality.of(context),
            textScaler: scaler,
          )..layout(
            maxWidth: (box.maxWidth - width - gap).clamp(1.0, double.infinity),
          );
      final above = measure.didExceedMaxLines;
      measure.dispose();
      final heading = Text(title, style: style);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (above) ...[heading, const SizedBox(height: 14)],
          Row(
            children: [
              SizedBox(width: width, height: width / .71, child: cover),
              SizedBox(width: gap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!above) ...[heading, const SizedBox(height: 10)],
                    details,
                    if (wide) ...[const SizedBox(height: 18), actions],
                  ],
                ),
              ),
            ],
          ),
          if (!wide) ...[const SizedBox(height: 16), actions],
        ],
      );
    },
  );
}

class TitleDescription extends StatefulWidget {
  final String text;
  final int lines;
  const TitleDescription(this.text, {this.lines = 5, super.key});

  @override
  State<TitleDescription> createState() => _TitleDescriptionState();
}

class _TitleDescriptionState extends State<TitleDescription> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const style = TextStyle(
        fontSize: 15,
        height: 1.5,
        color: Color(0xffd2d1db),
      );
      final measure = TextPainter(
        text: TextSpan(
          text: widget.text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: widget.lines,
      )..layout(maxWidth: box.maxWidth);
      final more = measure.didExceedMaxLines;
      measure.dispose();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MotionSize(
            duration: motion(context),
            alignment: Alignment.topLeft,
            child: Text(
              widget.text,
              style: style,
              maxLines: expanded ? null : widget.lines,
              overflow: expanded ? TextOverflow.visible : TextOverflow.ellipsis,
            ),
          ),
          if (more)
            TextButton.icon(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => setState(() => expanded = !expanded),
              icon: AnimatedRotation(
                turns: expanded ? .5 : 0,
                duration: motion(context),
                child: const Icon(Icons.expand_more_rounded),
              ),
              label: Text(expanded ? 'Свернуть' : 'Полное описание'),
            ),
        ],
      );
    },
  );
}

class TitleAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? position;
  final VoidCallback? onPressed;

  const TitleAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.position,
    super.key,
  });

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    style: FilledButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      minimumSize: Size(0, position == null ? 52 : 64),
    ),
    onPressed: onPressed,
    icon: Icon(icon, size: 22),
    label: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        if (position != null) ...[
          const SizedBox(height: 3),
          Text(
            position!,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13,
              color: ink,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ],
    ),
  );
}
