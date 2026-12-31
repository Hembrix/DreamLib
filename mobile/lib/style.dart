import 'package:material_ui/material_ui.dart';

const background = Color(0xff101116);
const panel = Color(0xff191b22);
const softPanel = Color(0xff22242e);
const accent = Color(0xffb7a4ff);
const muted = Color(0xffa3a5b5);
const ink = Color(0xff20173c);
const radius = BorderRadius.all(Radius.circular(18));

ThemeData dreamTheme() {
  final colors =
      ColorScheme.fromSeed(
        seedColor: accent,
        brightness: Brightness.dark,
      ).copyWith(
        primary: accent,
        onPrimary: ink,
        surface: background,
        onSurface: const Color(0xfff6f5fb),
        surfaceContainer: panel,
        surfaceContainerHigh: softPanel,
        surfaceTint: Colors.transparent,
        onSurfaceVariant: muted,
        secondaryContainer: const Color(0xff3d335c),
        onSecondaryContainer: const Color(0xffe6deff),
        outlineVariant: const Color(0xff30313c),
      );
  return ThemeData(
    fontFamily: 'Roboto',
    colorScheme: colors,
    scaffoldBackgroundColor: background,
    splashFactory: InkRipple.splashFactory,
    dividerColor: colors.outlineVariant,
    appBarTheme: const AppBarTheme(
      backgroundColor: background,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontFamily: 'Roboto',
        color: Colors.white,
        fontSize: 19,
        fontWeight: FontWeight.w700,
        letterSpacing: -.45,
      ),
    ),
    cardTheme: const CardThemeData(
      color: panel,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: panel,
      border: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: accent, width: 1.4),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        textStyle: const TextStyle(
          fontFamily: 'Roboto',
          fontWeight: FontWeight.w700,
          fontSize: 15,
        ),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(15)),
        ),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: panel,
      showDragHandle: true,
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: softPanel,
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: panel,
      elevation: 0,
      height: 70,
      indicatorColor: const Color(0xff393050),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontFamily: 'Roboto',
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: states.contains(WidgetState.selected) ? accent : muted,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 23,
          color: states.contains(WidgetState.selected) ? accent : muted,
        ),
      ),
    ),
  );
}

Duration motion(BuildContext context, [int ms = 230]) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : Duration(milliseconds: ms);

class MotionSize extends StatelessWidget {
  final AlignmentGeometry alignment;
  final Widget child;
  final Curve curve;
  final Duration duration;
  const MotionSize({
    required this.child,
    required this.duration,
    required this.alignment,
    this.curve = Curves.easeOutCubic,
    super.key,
  });
  @override
  Widget build(BuildContext context) => duration == Duration.zero
      ? child
      : AnimatedSize(
          duration: duration,
          alignment: alignment,
          curve: curve,
          child: child,
        );
}

class Reveal extends StatelessWidget {
  final Widget child;
  final int order;
  const Reveal({required this.child, this.order = 0, super.key});
  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final start = order.clamp(0, 5) * 0.065;
    return TweenAnimationBuilder<double>(
      duration: Duration(milliseconds: 260 + order.clamp(0, 5) * 32),
      tween: Tween(begin: 0, end: 1),
      curve: Interval(start, 1, curve: Curves.easeOutCubic),
      child: child,
      builder: (_, value, content) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, 12 * (1 - value)),
          child: content,
        ),
      ),
    );
  }
}

/// Split related lists across a tablet and keep a single scroll on phones.
class AdaptiveColumns extends StatelessWidget {
  final Widget first;
  final Widget second;
  const AdaptiveColumns(this.first, this.second, {super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (box.maxWidth < MediaQuery.textScalerOf(context).scale(630)) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [first, const SizedBox(height: 12), second],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: first),
          const SizedBox(width: 20),
          Expanded(child: second),
        ],
      );
    },
  );
}

class ReleaseBadge extends StatelessWidget {
  final int count;
  final String label;
  const ReleaseBadge(this.count, this.label, {super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$label · $count',
    excludeSemantics: true,
    child: DecoratedBox(
      decoration: const BoxDecoration(color: accent, borderRadius: radius),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(
          count > 99 ? '99+' : '+$count',
          style: const TextStyle(
            color: ink,
            fontWeight: FontWeight.w700,
            fontSize: 12,
          ),
        ),
      ),
    ),
  );
}

class AnimatedMeter extends StatelessWidget {
  final double value;
  const AnimatedMeter(this.value, {super.key});
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    duration: motion(context, 340),
    curve: Curves.easeOutCubic,
    tween: Tween(begin: 0, end: value.clamp(0, 1)),
    builder: (_, v, _) => LinearProgressIndicator(
      value: v,
      backgroundColor: const Color(0xff413b54),
      color: accent,
      minHeight: 4,
      borderRadius: radius,
    ),
  );
}
