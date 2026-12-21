import 'dart:async';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:flutter/scheduler.dart';
import 'package:image_size_getter/image_size_getter.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'library.dart';
import 'download.dart';
import 'reading_options.dart';
import 'reader_device.dart';
import 'style.dart';

class Reader extends StatefulWidget {
  final List<Chapter> chapters;
  final int index;
  final History history;
  final List<ArchiveFile>? files;
  final Transfer? transfer;
  final String? onlineBook;
  final bool more;
  const Reader(this.chapters, this.index, this.history, {super.key})
    : files = null,
      transfer = null,
      onlineBook = null,
      more = false;
  Reader.online(
    String id,
    String title,
    String book,
    Transfer data,
    this.history, {
    this.more = false,
    super.key,
  }) : files = null,
       transfer = data,
       onlineBook = book,
       index = 0,
       chapters = [Chapter(id, title, List.filled(data.pages.length, ''))];
  Reader.archive(
    String id,
    String title,
    List<ArchiveFile> pages,
    this.history, {
    super.key,
  }) : files = pages,
       transfer = null,
       onlineBook = null,
       more = false,
       index = 0,
       chapters = [Chapter(id, title, pages.map((f) => f.name).toList())];
  @override
  State<Reader> createState() => _ReaderState();
}

// Cumulative offsets keep the same fractional page visible on resize.
class StripLayout {
  final List<double> offsets = [0];
  final double gap, width;
  StripLayout(this.width, this.gap, List<double> ratios) {
    for (final ratio in ratios) {
      offsets.add(offsets.last + ratio * width + gap);
    }
  }
  double pixels(double page) {
    final i = page.floor();
    return offsets[i] + (page - i) * (offsets[i + 1] - offsets[i] - gap);
  }

  double pageAt(double pixels) {
    var lo = 0, hi = offsets.length - 1;
    while (hi - lo > 1) {
      final mid = (lo + hi) ~/ 2;
      if (offsets[mid] <= pixels) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return lo +
        ((pixels - offsets[lo]) / (offsets[lo + 1] - offsets[lo] - gap)).clamp(
          0.0,
          0.99999,
        );
  }
}

class _ReaderState extends State<Reader> with SingleTickerProviderStateMixin {
  Chapter get chapter => widget.chapters[widget.index];
  int get count => chapter.pages.length;
  String get book =>
      widget.onlineBook ?? (widget.files == null ? 'demo' : chapter.id);
  bool get hasNext => widget.more || widget.index + 1 < widget.chapters.length;
  late ReadingOptions o = ReadingOptions.load(
    widget.history.settings,
    book,
    widget.files == null,
  );
  late double position = (widget.history.positions[chapter.id] ?? 0).clamp(
    0.0,
    count - 0.001,
  );
  int get page => position.floor();
  late final ratios =
      widget.transfer?.pages.map((p) => p.height / p.width).toList() ??
      widget.files?.map((f) {
        final size = img.ImageSizeGetter.getSizeResult(
          img.MemoryInput(f.content),
        ).size;
        return size.needRotate
            ? size.width / size.height
            : size.height / size.width;
      }).toList() ??
      List.filled(count, 4 / 3);
  StripLayout? layout;
  ScrollController? scroll;
  PageController? pager;
  Timer? timer;
  final zoom = TransformationController();
  late final Ticker ticker;
  late final AppLifecycleListener life;
  late final device = ReaderDevice(turn);
  bool currentRoute = false;
  Duration previous = Duration.zero;
  bool visible = true, zoomed = false;
  bool get playing => ticker.isActive;

  @override
  void initState() {
    super.initState();
    ticker = createTicker(tick);
    life = AppLifecycleListener(
      onInactive: () {
        device.release();
        stop();
        save();
      },
      onResume: syncDevice,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) save();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    currentRoute = ModalRoute.of(context)?.isCurrent ?? false;
    syncDevice();
  }

  void syncDevice() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (currentRoute && (state == null || state == AppLifecycleState.resumed)) {
      device.activate(keepAwake: o.keepAwake, volumeKeys: o.volumeKeys);
    } else {
      device.release();
    }
  }

  void save() {
    timer?.cancel();
    widget.history.save(chapter.id, position);
  }

  void updatePosition(double next) {
    final old = page;
    position = next;
    if (old != page) {
      setState(() {});
      save();
    }
    timer?.cancel();
    timer = Timer(const Duration(milliseconds: 300), save);
  }

  void tick(Duration elapsed) {
    final delta = elapsed - previous;
    previous = elapsed;
    final c = scroll;
    if (c == null || !c.hasClients) return;
    final end = c.position.maxScrollExtent;
    final target =
        c.offset + min(delta.inMicroseconds / 1000000, 0.1) * o.speed;
    c.jumpTo(min(target, end));
    if (target >= end) stop();
  }

  void stop() {
    if (!playing) return;
    ticker.stop();
    setState(() => visible = true);
    save();
  }

  void start() {
    previous = Duration.zero;
    ticker.start();
    setState(() => visible = false);
  }

  void finish() {
    stop();
    save();
    if (widget.transfer != null) {
      Navigator.pop(context, widget.more);
    } else if (hasNext) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) =>
              Reader(widget.chapters, widget.index + 1, widget.history),
        ),
      );
    } else {
      Navigator.pop(context);
    }
  }

  Future<void> jumpDialog() async {
    String number = "";
    String? error;
    final target = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (_, redraw) {
          void submit() {
            final n = int.tryParse(number.trim());
            if (n == null || n < 1 || n > count) {
              redraw(() => error = 'Введите число от 1 до $count');
              return;
            }
            Navigator.pop(ctx, n - 1);
          }

          return AlertDialog(
            title: const Text('Перейти к странице'),
            content: TextField(
              onChanged: (v) => number = v,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Номер от 1 до $count',
                errorText: error,
              ),
              onSubmitted: (_) => submit(),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Отмена'),
              ),
              FilledButton(onPressed: submit, child: const Text('Перейти')),
            ],
          );
        },
      ),
    );

    if (mounted && target != null) go(target, animate: false);
  }

  void go(int target, {bool animate = true}) {
    stop();
    if (target < 0 || target >= count) return;
    if (o.strip) {
      final c = scroll!;
      final next = min(
        layout!.pixels(target.toDouble()),
        c.position.maxScrollExtent,
      );
      // Avoid scrolling through many screens of a tall webtoon image.
      if (animate &&
          (next - c.offset).abs() <= c.position.viewportDimension * 1.25) {
        slide(c, next);
      } else {
        c.jumpTo(next);
      }
    } else {
      final duration = motion(context, 235);
      if (animate && duration != Duration.zero && !zoomed) {
        pager!.animateToPage(
          target,
          duration: duration,
          curve: Curves.easeOutCubic,
        );
      } else {
        pager!.jumpToPage(target);
      }
    }
  }

  void slide(ScrollController c, double next) {
    final duration = motion(context, 220);
    if (duration == Duration.zero) {
      c.jumpTo(next);
    } else {
      c.animateTo(next, duration: duration, curve: Curves.easeOutCubic);
    }
  }

  void tap(TapUpDetails event, Size size) {
    if (playing) {
      stop();
      return;
    }
    final point = event.localPosition;
    final action = o.action(point.dx / size.width, point.dy / size.height);
    if (action == 0 || zoomed) {
      setState(() => visible = !visible);
      return;
    }
    turn(action);
  }

  void turn(int action) {
    if (!mounted || !currentRoute) return;
    if (playing) stop();
    if (o.strip) {
      final c = scroll;
      if (c == null || !c.hasClients || !c.position.hasContentDimensions) {
        return;
      }
      final next = c.offset + action * c.position.viewportDimension * 0.85;
      slide(c, next.clamp(0.0, c.position.maxScrollExtent));
    } else if (pager?.hasClients == true) {
      go(page + action);
    }
  }

  Future<void> settings() async {
    stop();
    save();
    final panel = StatefulBuilder(
      builder: (context, rebuild) => OptionsPanel(
        o,
        () {
          setState(() {
            zoom.value = Matrix4.identity();
            zoomed = false;
          });
        },
        () {
          setState(() {
            zoom.value = Matrix4.identity();
            zoomed = false;
            o = ReadingOptions(widget.files == null);
          });
          rebuild(() {});
        },
      ),
    );
    if (MediaQuery.sizeOf(context).width >= 700) {
      await showDialog<void>(
        context: context,
        builder: (_) => Align(
          alignment: Alignment.centerRight,
          child: Material(child: SizedBox(width: 390, child: panel)),
        ),
      );
    } else {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => FractionallySizedBox(heightFactor: 0.80, child: panel),
      );
    }
    if (!mounted) return;
    try {
      await o.persist(widget.history.settings, book);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось сохранить настройки')),
        );
      }
    }
  }

  @override
  void dispose() {
    device.release();
    timer?.cancel();
    life.dispose();
    zoom.dispose();
    ticker.dispose();
    scroll?.dispose();
    pager?.dispose();
    super.dispose();
  }

  Widget picture(int i) {
    final files = widget.files;
    final image = widget.transfer != null
        ? OnlinePicture(widget.transfer!, i, key: ValueKey(i))
        : files == null
        ? Image.asset(
            'assets/${chapter.pages[i]}',
            fit: BoxFit.contain,
            semanticLabel: 'Кадр ${i + 1}',
          )
        : Image.memory(
            files[i].content,
            fit: BoxFit.contain,
            semanticLabel: 'Страница ${i + 1}',
            errorBuilder: (_, _, _) =>
                const Center(child: Text('Ошибка изображения')),
          );
    if (o.brightness == 100) return image;
    return ColorFiltered(
      colorFilter: ColorFilter.mode(
        Colors.black.withValues(alpha: 1 - o.brightness / 100),
        BlendMode.srcATop,
      ),
      child: image,
    );
  }

  Widget strip(BoxConstraints box) {
    final width = min(box.maxWidth, 680.0) * o.width / 100;
    if (scroll == null || layout?.width != width || layout?.gap != o.gap) {
      scroll?.dispose();
      final geometry = layout = StripLayout(width, o.gap, ratios);
      final c = scroll = ScrollController(
        initialScrollOffset: geometry.pixels(position),
        keepScrollOffset: false,
      );
      c.addListener(() => updatePosition(geometry.pageAt(c.offset)));
    }
    return Center(
      child: SizedBox(
        width: width,
        child: ListView.builder(
          key: ObjectKey(scroll),
          controller: scroll,
          itemCount: count + 1,
          itemExtentBuilder: (i, _) => i < count
              ? ratios[i] * width + o.gap
              : max(100.0, box.maxHeight - ratios.last * width),
          itemBuilder: (_, i) {
            if (i == count) {
              return Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: FilledButton(
                    onPressed: finish,
                    child: Text(hasNext ? 'Следующая глава' : 'К списку'),
                  ),
                ),
              );
            }
            return Padding(
              padding: EdgeInsets.only(bottom: o.gap),
              child: picture(i),
            );
          },
        ),
      ),
    );
  }

  Widget pages() {
    pager ??= PageController(initialPage: page, keepPage: false);
    return InteractiveViewer(
      transformationController: zoom,
      maxScale: 5,
      panEnabled: zoomed,
      onInteractionUpdate: (_) {
        final active = zoom.value.getMaxScaleOnAxis() > 1.001;
        if (active != zoomed) setState(() => zoomed = active);
      },
      child: PageView.builder(
        controller: pager,
        reverse: o.rtl,
        itemCount: count,
        physics: zoomed ? const NeverScrollableScrollPhysics() : null,
        onPageChanged: (i) {
          zoomed = false;
          zoom.value = Matrix4.identity();
          if (i != page) updatePosition(i.toDouble());
        },
        itemBuilder: (_, i) => Center(
          child: FractionallySizedBox(
            widthFactor: o.width / 100,
            child: SizedBox.expand(child: picture(i)),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (o.strip) {
      pager?.dispose();
      pager = null;
    } else {
      scroll?.dispose();
      scroll = null;
    }
    final reverse = !o.strip && o.rtl;
    final controls = Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        IconButton(
          tooltip: 'Предыдущая страница',
          onPressed: page == 0 ? null : () => go(page - 1),
          icon: Icon(reverse ? Icons.chevron_right : Icons.chevron_left),
        ),
        if (o.number)
          Flexible(
            child: TextButton(
              onPressed: jumpDialog,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: AnimatedSwitcher(
                  duration: motion(context, 155),
                  child: Text('${page + 1} / $count', key: ValueKey(page)),
                ),
              ),
            ),
          ),
        IconButton(
          tooltip: 'Следующая страница',
          onPressed: page + 1 < count ? () => go(page + 1) : null,
          icon: Icon(reverse ? Icons.chevron_left : Icons.chevron_right),
        ),
        if (o.strip)
          IconButton(
            tooltip: 'Автопрокрутка',
            onPressed: start,
            icon: const Icon(Icons.play_arrow_rounded),
          ),
        if (!o.strip && page + 1 == count)
          IconButton(
            tooltip: hasNext ? 'Следующая глава' : 'К списку',
            onPressed: finish,
            icon: const Icon(Icons.done),
          ),
        IconButton(
          tooltip: 'Настройки чтения',
          onPressed: settings,
          icon: const Icon(Icons.tune),
        ),
      ],
    );
    return PopScope(
      onPopInvokedWithResult: (ok, _) {
        if (ok) save();
      },
      child: Scaffold(
        backgroundColor: o.light ? const Color(0xfffaf7ef) : Colors.black,
        body: SafeArea(
          child: Column(
            children: [
              _ReaderBar(
                visible: visible,
                top: true,
                child: SizedBox(
                  height: kToolbarHeight,
                  child: AppBar(
                    primary: false,
                    title: Text(
                      widget.files == null && widget.transfer == null
                          ? '${chapter.id}. ${chapter.name}'
                          : chapter.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    actions: [
                      if (widget.transfer != null)
                        DownloadButton(widget.transfer!),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (_, box) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (event) => tap(event, box.biggest),
                    child: NotificationListener<ScrollStartNotification>(
                      onNotification: (n) {
                        if (n.dragDetails != null) stop();
                        return false;
                      },
                      child: o.strip ? strip(box) : pages(),
                    ),
                  ),
                ),
              ),
              _ReaderBar(
                visible: visible,
                top: false,
                child: Material(
                  color: panel,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (o.number)
                        ExcludeSemantics(
                          child: AnimatedMeter((page + 1) / count),
                        ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 650),
                          child: controls,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Each bar slides towards its edge. Hidden controls cannot intercept taps
// or be reached by TalkBack. The strip keeps its controller and page offset.
class _ReaderBar extends StatelessWidget {
  final bool visible, top;
  final Widget child;
  const _ReaderBar({
    required this.visible,
    required this.top,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final duration = motion(context, 200);
    if (duration == Duration.zero) {
      return visible ? child : const SizedBox.shrink();
    }
    return TweenAnimationBuilder<double>(
      duration: duration,
      curve: Curves.easeOutCubic,
      tween: Tween(end: visible ? 1.0 : 0.0),
      child: IgnorePointer(
        ignoring: !visible,
        child: ExcludeSemantics(excluding: !visible, child: child),
      ),
      builder: (context, value, bar) {
        if (value == 0) return const SizedBox.shrink();
        return ClipRect(
          child: Align(
            alignment: top ? Alignment.bottomCenter : Alignment.topCenter,
            heightFactor: value,
            child: bar,
          ),
        );
      },
    );
  }
}
