import 'package:material_ui/material_ui.dart';

import 'style.dart';

class SubscriptionHeader extends StatelessWidget {
  final Widget? cover;
  final Widget? trailing;
  final String title;
  final String subtitle;
  final String? detail;
  final bool failed;
  final VoidCallback onOpen;
  const SubscriptionHeader({
    required this.cover,
    required this.title,
    required this.subtitle,
    required this.onOpen,
    this.failed = false,
    this.detail,
    this.trailing,
    super.key,
  });

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onOpen,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
      child: Row(
        children: [
          if (cover != null) ...[
            SizedBox(width: 46, height: 64, child: cover),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: accent, fontSize: 13),
                ),
                if (detail != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    detail!,
                    style: TextStyle(
                      fontSize: 12,
                      color: failed ? const Color(0xffffbca6) : muted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          trailing ??
              const SizedBox(
                width: 48,
                child: Icon(Icons.chevron_right_rounded, color: muted),
              ),
        ],
      ),
    ),
  );
}
