import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

/* ------------------------------------------------------------------ */
/*  Analytics Bento: Flutter port of the vasnev.art React component.   */
/*  Four live cards (line, mirrored waves, treemap, seasonality        */
/*  radar). CustomPaint only, no chart library. Surfaces and text come */
/*  from the Theme's ColorScheme; chart colors are fixed below.        */
/* ------------------------------------------------------------------ */

class BentoPoint {
  const BentoPoint(this.label, this.value);
  final String label;
  final double value;
}

class BentoHeadline {
  const BentoHeadline({required this.label, required this.value, this.delta, this.note, this.caption, required this.series});
  final String label;
  final double value;
  final double? delta; // percent vs previous period, null = no comparison
  final String? note;
  final String? caption;
  final List<BentoPoint> series;
}

class BentoWaves {
  const BentoWaves({
    required this.label,
    required this.count,
    this.delta,
    this.note,
    required this.top,
    required this.bottom,
    required this.axis,
    required this.topLabel,
    required this.bottomLabel,
    this.priorLabel = 'Prior weeks',
    this.currentLabel = 'this week',
  });
  final String label;
  final int count;
  final double? delta;
  final String? note;

  /// one value per axis slot; first list is the current period, the rest are prior periods
  final List<List<double>> top, bottom;
  final List<String> axis;
  final String topLabel, bottomLabel, priorLabel, currentLabel;
}

class BentoItem {
  const BentoItem(this.name, this.values, {this.color, this.lightInk = false});
  final String name;

  /// one value per period, same order as `BentoCategories.periods`
  final List<double> values;
  final Color? color; // null = neutral tile
  final bool lightInk;
}

class BentoPeriod {
  const BentoPeriod(this.label, this.total, {this.delta, this.compare = ''});
  final String label;
  final double total;
  final double? delta;
  final String compare;
}

class BentoCategories {
  const BentoCategories({required this.title, required this.periods, required this.items, this.columns, this.rows = const []});
  final String title;
  final List<BentoPeriod> periods;
  final List<BentoItem> items;
  final List<String>? columns;
  final List<(String, List<String>)> rows;
}

class BentoStat {
  const BentoStat(this.label, this.value, {this.delta, this.note = ''});
  final String label;
  final double value;
  final double? delta;
  final String note;
}

class BentoYear {
  const BentoYear(this.label, this.values, {this.stats = const [], this.rows = const []});
  final String label;
  final List<double> values;
  final List<BentoStat> stats;
  final List<(String, String)> rows;
}

class BentoSeasonality {
  const BentoSeasonality({required this.title, required this.years, this.axis = _months});
  final String title;
  final List<BentoYear> years;
  final List<String> axis;
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/* ---------------- helpers ---------------- */

const _ease = Cubic(.2, .9, .25, 1);
const _topColors = [Color(0xFF22D3EE), Color(0xFF3C2CFF)];
const _bottomColors = [Color(0xFFFFB800), Color(0xFFFF3DA5)];
final _money = NumberFormat.currency(symbol: r'$', decimalDigits: 2);
final _int = NumberFormat.decimalPattern('en_US');
String bentoMoney(double v) => _money.format(v);

bool _reduce(BuildContext c) => MediaQuery.maybeOf(c)?.disableAnimations ?? false;
bool _dark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;

TextStyle _mono(double size, Color color) => TextStyle(
      fontFamily: 'monospace',
      fontFamilyFallback: const ['RobotoMono', 'Menlo', 'Consolas'],
      fontSize: size,
      fontWeight: FontWeight.w500,
      color: color,
      height: 1,
      letterSpacing: -0.04 * size,
      fontFeatures: const [ui.FontFeature.tabularFigures()],
    );

/// smooth path through points (catmull-rom as cubic beziers)
Path _smooth(List<Offset> p) {
  final path = Path();
  if (p.length < 2) return path;
  Offset g(int i) => p[i.clamp(0, p.length - 1)];
  path.moveTo(p[0].dx, p[0].dy);
  const k = 0.18;
  for (var i = 0; i < p.length - 1; i++) {
    final p0 = g(i - 1), p1 = g(i), p2 = g(i + 1), p3 = g(i + 2);
    path.cubicTo(p1.dx + (p2.dx - p0.dx) * k, p1.dy + (p2.dy - p0.dy) * k, p2.dx - (p3.dx - p1.dx) * k,
        p2.dy - (p3.dy - p1.dy) * k, p2.dx, p2.dy);
  }
  return path;
}

class _CountUp extends StatelessWidget {
  const _CountUp(this.value, this.style, {this.format, this.ms = 1100});
  final double value;
  final TextStyle style;
  final String Function(double)? format;
  final int ms;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: value),
        duration: _reduce(context) ? Duration.zero : Duration(milliseconds: ms),
        curve: Curves.easeOutCubic,
        builder: (_, v, __) => Text((format ?? bentoMoney)(v), style: style, maxLines: 1, softWrap: false),
      );
}

/// Arrow + percent. Spending going up reads red, going down reads green.
class _Delta extends StatelessWidget {
  const _Delta(this.pct, {this.size = 14});
  final double? pct;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = pct;
    if (p == null || !p.isFinite) return const SizedBox.shrink();
    final up = p > 0, dark = _dark(context);
    final color = up
        ? (dark ? const Color(0xFFFB7185) : const Color(0xFFE11D48))
        : (dark ? const Color(0xFF34D399) : const Color(0xFF059669));
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(up ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: size * .9, color: color),
      const SizedBox(width: 2),
      Text('${p.abs().toStringAsFixed(1)}%',
          style: TextStyle(fontSize: size, fontWeight: FontWeight.w600, color: color, letterSpacing: -.02 * size)),
    ]);
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child, required this.sm, required this.label});
  final Widget child;
  final bool sm;
  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      label: label,
      child: Container(
        padding: EdgeInsets.all(sm ? 24 : 20),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: cs.outlineVariant),
          boxShadow: const [BoxShadow(color: Color(0x0D000000), blurRadius: 3, offset: Offset(0, 1))],
        ),
        child: child,
      ),
    );
  }
}

/// Rounded, bordered, muted well the line and wave charts sit in.
class _Well extends StatelessWidget {
  const _Well({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withOpacity(_dark(context) ? .3 : .4),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: child,
    );
  }
}

/// Touch (tap / horizontal drag) and mouse hover both report a local position.
class _Scrub extends StatelessWidget {
  const _Scrub({required this.onAt, required this.onClear, required this.child});
  final void Function(Offset) onAt;
  final VoidCallback onClear;
  final Widget child;

  @override
  Widget build(BuildContext context) => MouseRegion(
        onHover: (e) => onAt(e.localPosition),
        onExit: (_) => onClear(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => onAt(d.localPosition),
          onHorizontalDragStart: (d) => onAt(d.localPosition),
          onHorizontalDragUpdate: (d) => onAt(d.localPosition),
          child: child,
        ),
      );
}

/* ---------------- tooltip ---------------- */

class _Tip extends StatelessWidget {
  const _Tip({required this.anchor, required this.title, required this.rows});
  final Offset anchor;
  final String title;
  final List<(String, String, Color?)> rows;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Positioned.fill(
      child: IgnorePointer(
        child: CustomSingleChildLayout(
          delegate: _TipLayout(anchor),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: (_dark(context) ? const Color(0xFF18181B) : Colors.white).withOpacity(.96),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: cs.outlineVariant),
              boxShadow: [BoxShadow(color: Colors.black.withOpacity(.12), blurRadius: 16, offset: const Offset(0, 6))],
            ),
            child: IntrinsicWidth(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                Text(title, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                const SizedBox(height: 4),
                for (final (label, value, color) in rows)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(children: [
                      if (color != null) ...[
                        Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
                        const SizedBox(width: 6),
                      ],
                      Text(label, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                      const Spacer(),
                      const SizedBox(width: 12),
                      Text(value, style: _mono(12, cs.onSurface)),
                    ]),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _TipLayout extends SingleChildLayoutDelegate {
  _TipLayout(this.anchor);
  final Offset anchor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) => c.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) {
    var l = anchor.dx + 14, t = anchor.dy - child.height - 12;
    if (l + child.width > size.width - 4) l = anchor.dx - child.width - 14;
    if (t < 4) t = anchor.dy + 16;
    return Offset(l.clamp(4, math.max(4, size.width - child.width - 4)).toDouble(),
        t.clamp(4, math.max(4, size.height - child.height - 4)).toDouble());
  }

  @override
  bool shouldRelayout(_TipLayout old) => old.anchor != anchor;
}

/* ---------------- segmented control ---------------- */

class _Segmented extends StatelessWidget {
  const _Segmented({required this.items, required this.value, required this.onChanged});
  final List<String> items;
  final int value;
  final ValueChanged<int> onChanged;
  static const _w = 58.0;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), cs = t.colorScheme;
    return Container(
      height: 30,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
      child: SizedBox(
        width: _w * items.length,
        child: Stack(children: [
          AnimatedPositioned(
            duration: _reduce(context) ? Duration.zero : const Duration(milliseconds: 300),
            curve: _ease,
            left: value * _w,
            top: 0,
            bottom: 0,
            width: _w,
            child: Container(
              decoration: BoxDecoration(
                color: t.scaffoldBackgroundColor,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: cs.outlineVariant),
                boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 2, offset: Offset(0, 1))],
              ),
            ),
          ),
          Row(children: [
            for (var i = 0; i < items.length; i++)
              Semantics(
                button: true,
                selected: i == value,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(i),
                  child: SizedBox(
                    width: _w,
                    child: Center(
                      child: Text(items[i],
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              letterSpacing: -.12,
                              color: i == value ? cs.onSurface : cs.onSurfaceVariant)),
                    ),
                  ),
                ),
              ),
          ]),
        ]),
      ),
    );
  }
}

/* ---------------- A: line ---------------- */

class _LineGeo {
  _LineGeo(this.v, this.size) {
    final lo = v.reduce(math.min), hi = v.reduce(math.max), span = hi - lo == 0 ? 1.0 : hi - lo;
    final raw = span / 4, mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    step = [1, 2, 2.5, 5, 10].map((m) => m * mag).firstWhere((s) => s >= raw, orElse: () => raw);
    mn = lo - span * .45;
    mx = hi + span * .08;
    for (var t = (lo / step).ceil() * step; t <= hi + 1e-9; t += step) {
      ticks.add(t);
    }
    pts = [for (var i = 0; i < v.length; i++) Offset(14 + _f(i) * (size.width - 66), y(v[i]))];
  }

  final List<double> v;
  final Size size;
  late final double step, mn, mx;
  final ticks = <double>[];
  late final List<Offset> pts;

  double _f(int i) => v.length < 2 ? 0 : i / (v.length - 1);
  double y(double x) => 30 + (1 - (x - mn) / (mx - mn)) * (size.height - 44);
  int indexAt(double x) => ((x - 14) / (size.width - 66) * (v.length - 1)).round().clamp(0, v.length - 1);
  String compact(double x) => x >= 1000
      ? '${(x / 1000).toStringAsFixed(step < 1000 ? 1 : 0)}K'
      : x.toStringAsFixed(step < 1 ? 2 : (x == x.roundToDouble() ? 0 : 1));
}

class _LineChart extends StatefulWidget {
  const _LineChart({required this.series, this.caption, required this.colors});
  final List<BentoPoint> series;
  final String? caption;
  final List<Color> colors;

  @override
  State<_LineChart> createState() => _LineChartState();
}

class _LineChartState extends State<_LineChart> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..forward();
  late final _draw = CurvedAnimation(parent: _c, curve: const Interval(.125, 1, curve: Cubic(.3, .8, .2, 1)));
  int? _hover;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduce(context)) _c.value = 1;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final vals = [for (final p in widget.series) p.value];
    if (vals.isEmpty) return const _Well(child: SizedBox.expand());
    return _Well(
      child: LayoutBuilder(builder: (context, box) {
        final geo = _LineGeo(vals, box.biggest);
        final h = _hover;
        return _Scrub(
          onAt: (o) => setState(() => _hover = geo.indexAt(o.dx)),
          onClear: () => setState(() => _hover = null),
          child: Stack(children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _LinePainter(
                    geo: geo,
                    colors: widget.colors,
                    draw: _draw,
                    hover: h,
                    border: cs.outlineVariant,
                    mutedFg: cs.onSurfaceVariant,
                    card: cs.surface),
              ),
            ),
            if (widget.caption != null)
              Positioned(
                left: 12,
                top: 10,
                child: Text(widget.caption!,
                    style: TextStyle(fontSize: 11, letterSpacing: -.11, color: cs.onSurfaceVariant)),
              ),
            if (h != null)
              _Tip(
                  anchor: geo.pts[h],
                  title: widget.series[h].label,
                  rows: [('Spent', bentoMoney(vals[h]), widget.colors[1])]),
          ]),
        );
      }),
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter({
    required this.geo,
    required this.colors,
    required this.draw,
    required this.hover,
    required this.border,
    required this.mutedFg,
    required this.card,
  }) : super(repaint: draw);

  final _LineGeo geo;
  final List<Color> colors;
  final Animation<double> draw;
  final int? hover;
  final Color border, mutedFg, card;

  void _dot(Canvas c, Offset p) {
    c.drawCircle(p, 4.5, Paint()..color = colors[1]);
    c.drawCircle(p, 4.5, Paint()
      ..color = card
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final full = Offset.zero & size;
    final grid = Paint()
      ..color = border
      ..strokeWidth = 1;
    for (final v in geo.ticks) {
      final y = geo.y(v);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
      final tp = TextPainter(
          text: TextSpan(text: geo.compact(v), style: _mono(10, mutedFg)), textDirection: ui.TextDirection.ltr)
        ..layout();
      tp.paint(canvas, Offset(size.width - 10 - tp.width, y - 5 - tp.height));
    }

    final pts = geo.pts, line = _smooth(pts);
    final area = Path.from(line)
      ..lineTo(pts.last.dx, size.height)
      ..lineTo(pts.first.dx, size.height)
      ..close();
    canvas.saveLayer(full, Paint());
    canvas.drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [colors[1].withOpacity(.18), colors[1].withOpacity(0)],
          ).createShader(full));
    canvas.drawRect(
        full,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = const LinearGradient(colors: [Color(0x33FFFFFF), Color(0xFFFFFFFF)]).createShader(full));
    canvas.restore();

    var drawn = line;
    if (draw.value < 1) {
      drawn = Path();
      for (final m in line.computeMetrics()) {
        drawn.addPath(m.extractPath(0, m.length * draw.value), Offset.zero);
      }
    }
    final bounds = line.getBounds();
    canvas.drawPath(
        drawn,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round
          ..shader = LinearGradient(colors: colors).createShader(bounds.width < 1 ? full : bounds));
    _dot(canvas, pts.last);

    final h = hover;
    if (h != null) {
      canvas.drawLine(Offset(pts[h].dx, 0), Offset(pts[h].dx, size.height), Paint()..color = mutedFg.withOpacity(.5));
      _dot(canvas, pts[h]);
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) => true;
}

/* ---------------- B: mirrored waves ---------------- */

class _WavesChart extends StatefulWidget {
  const _WavesChart({required this.data});
  final BentoWaves data;

  @override
  State<_WavesChart> createState() => _WavesChartState();
}

class _WavesChartState extends State<_WavesChart> with SingleTickerProviderStateMixin {
  final _t = ValueNotifier<double>(0);
  late final _ticker = createTicker((e) => _t.value = e.inMicroseconds / 1e6);
  int? _hover;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // ponytail: breathes forever while visible, like the original; stops when the screen is popped.
    if (_reduce(context)) {
      _ticker.stop();
    } else if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final d = widget.data, n = d.top.isEmpty ? 0 : d.top[0].length;
    if (n < 2) return const _Well(child: SizedBox.expand());
    return _Well(
      child: LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth;
        double x(int i) => 24 + i / (n - 1) * (w - 48);
        final h = _hover;
        return _Scrub(
          onAt: (o) => setState(() => _hover = ((o.dx - 24) / (w - 48) * (n - 1)).round().clamp(0, n - 1)),
          onClear: () => setState(() => _hover = null),
          child: Stack(children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _WavesPainter(
                  data: d,
                  t: _t,
                  reduce: _reduce(context),
                  hover: h,
                  border: cs.outlineVariant,
                  mutedFg: cs.onSurfaceVariant,
                ),
              ),
            ),
            if (h != null)
              _Tip(anchor: Offset(x(h), 12), title: '${d.axis[h]} · ${d.currentLabel}', rows: [
                (d.topLabel, bentoMoney(d.top[0][h]), _topColors[0]),
                (d.bottomLabel, bentoMoney(d.bottom[0][h]), _bottomColors[1]),
              ]),
          ]),
        );
      }),
    );
  }
}

class _WavesPainter extends CustomPainter {
  _WavesPainter({
    required this.data,
    required this.t,
    required this.reduce,
    required this.hover,
    required this.border,
    required this.mutedFg,
  }) : super(repaint: t);

  final BentoWaves data;
  final ValueNotifier<double> t;
  final bool reduce;
  final int? hover;
  final Color border, mutedFg;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height, n = data.top[0].length;
    final mx = math.max(1.0, [...data.top, ...data.bottom].expand((e) => e).fold(0.0, math.max));
    const pad = 18.0;
    final mid = h / 2, amp = h / 2 - 14;
    double x(int i) => pad + 6 + i / (n - 1) * (w - 2 * pad - 12);

    final tick = Paint()
      ..color = mutedFg.withOpacity(.5)
      ..strokeWidth = 1;
    for (var i = 0; i < 9; i++) {
      final y = 10 + (h - 20) * i / 8;
      canvas.drawLine(Offset(8, y), Offset(14, y), tick);
      canvas.drawLine(Offset(w - 14, y), Offset(w - 8, y), tick);
    }
    canvas.drawLine(Offset(pad + 6, mid), Offset(w - pad - 6, mid), Paint()..color = border);

    final time = t.value;
    final grow = reduce ? 1.0 : Curves.easeOutCubic.transform(math.min(1, time / 1.3));
    final span = Rect.fromLTRB(x(0), 0, x(n - 1), h);
    void wave(List<double> a, double dir, int k, List<Color> colors, List<double> stops) {
      final breathe = reduce ? 1.0 : 1 + math.sin(time * 1.2 + k * .9) * .035;
      final pts = [for (var i = 0; i < n; i++) Offset(x(i), mid + dir * (3 + a[i] / mx * amp * grow * breathe))];
      final op = k == 0 ? 1.0 : (k == 1 ? .55 : .3);
      canvas.drawPath(
          _smooth(pts),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = k == 0 ? 2.5 : 1.6
            ..strokeCap = StrokeCap.round
            ..shader = LinearGradient(colors: [for (final c in colors) c.withOpacity(op)], stops: stops)
                .createShader(span));
    }

    // priors first so the current period sits on top
    for (var k = data.top.length - 1; k >= 0; k--) {
      wave(data.top[k], -1, k, _topColors, const [.1, .9]);
    }
    for (var k = data.bottom.length - 1; k >= 0; k--) {
      wave(data.bottom[k], 1, k, _bottomColors, const [.15, .85]);
    }

    final hv = hover;
    if (hv != null) {
      canvas.drawLine(Offset(x(hv), 4), Offset(x(hv), h - 4), Paint()..color = mutedFg.withOpacity(.6));
    }
  }

  @override
  bool shouldRepaint(_WavesPainter old) => true;
}

/* ---------------- C: treemap ---------------- */

typedef BentoRect = ({String name, double v, double x, double y, double w, double h});

/// Squarified treemap layout. Items must be sorted by value, largest first, all > 0.
List<BentoRect> squarify(List<(String, double)> items, double x, double y, double w, double h) {
  final total = items.fold(0.0, (s, e) => s + e.$2);
  if (total <= 0) return [];
  final scale = w * h / total;
  var rest = [for (final (n, v) in items) (n, v, v * scale)];
  final out = <BentoRect>[];
  double worst(List<(String, double, double)> row, double len) {
    final s = row.fold(0.0, (a, b) => a + b.$3);
    final mx = row.map((r) => r.$3).reduce(math.max), mn = row.map((r) => r.$3).reduce(math.min);
    return math.max(len * len * mx / (s * s), s * s / (len * len * mn));
  }

  while (rest.isNotEmpty) {
    final len = math.min(w, h);
    final row = [rest[0]];
    var i = 1;
    while (i < rest.length && worst([...row, rest[i]], len) <= worst(row, len)) {
      row.add(rest[i++]);
    }
    rest = rest.sublist(i);
    final s = row.fold(0.0, (a, b) => a + b.$3);
    if (w >= h) {
      final cw = s / h;
      var cy = y;
      for (final r in row) {
        final rh = r.$3 / cw;
        out.add((name: r.$1, v: r.$2, x: x, y: cy, w: cw, h: rh));
        cy += rh;
      }
      x += cw;
      w -= cw;
    } else {
      final rh = s / w;
      var cx = x;
      for (final r in row) {
        final rw = r.$3 / rh;
        out.add((name: r.$1, v: r.$2, x: cx, y: y, w: rw, h: rh));
        cx += rw;
      }
      y += rh;
      h -= rh;
    }
  }
  return out;
}

class _Treemap extends StatefulWidget {
  const _Treemap({required this.data, required this.period, required this.height});
  final BentoCategories data;
  final int period;
  final double height;

  @override
  State<_Treemap> createState() => _TreemapState();
}

class _TreemapState extends State<_Treemap> {
  bool _placed = false;
  (String, Offset)? _hover;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _placed = true);
    });
  }

  @override
  void didUpdateWidget(_Treemap old) {
    super.didUpdateWidget(old);
    if (old.period != widget.period) _hover = null;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final d = widget.data, p = widget.period, hgt = widget.height;
    final byName = {for (final i in d.items) i.name: i};
    final items = [
      for (final i in d.items)
        if (i.values[p] > 0) (i.name, i.values[p])
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final total = items.fold(0.0, (s, e) => s + e.$2);
    if (total <= 0) {
      return SizedBox(
        height: hgt,
        child: Center(
          child: Text('No expenses in selected ${d.periods[p].label.toLowerCase()}',
              style: TextStyle(fontSize: 15, color: cs.onSurfaceVariant)),
        ),
      );
    }
    final neutral = Color.lerp(cs.onSurfaceVariant, cs.surfaceContainerHighest, .55)!;
    final dur = _reduce(context) ? Duration.zero : const Duration(milliseconds: 700);
    String share(double v) => '${(v / total * 100).toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '')}%';

    return LayoutBuilder(builder: (context, box) {
      const g = 6.0;
      final w0 = box.maxWidth;
      final rects = squarify(items, 0, 0, w0 + g, hgt + g);
      final hv = _hover;
      return SizedBox(
        height: hgt,
        child: Stack(clipBehavior: Clip.none, children: [
          for (final r in rects)
            Builder(builder: (context) {
              final item = byName[r.name]!;
              final bg = item.color ?? neutral;
              final ink = item.color == null ? cs.onSurface : (item.lightInk ? Colors.white : const Color(0xFF0A0A0A));
              final w = r.w - g, h = r.h - g, chars = bentoMoney(r.v).length;
              var fs = math.min(30.0, (w - 24 - 58) / (chars * .62));
              var showPct = true;
              if (fs < 17) {
                showPct = false;
                fs = math.min(30.0, (w - 24) / (chars * .62));
              }
              final tiny = fs < 12 || h < 54 || w < 60, showName = h >= 78 && w >= 96;
              return AnimatedPositioned(
                key: ValueKey(r.name),
                duration: dur,
                curve: _ease,
                left: _placed ? r.x : w0 / 2,
                top: _placed ? r.y : hgt / 2,
                width: _placed ? w : 0,
                height: _placed ? h : 0,
                child: GestureDetector(
                  onTapDown: (e) => setState(() => _hover = hv?.$1 == r.name ? null : (r.name, Offset(r.x, r.y) + e.localPosition)),
                  child: Semantics(
                    label: '${r.name}, ${bentoMoney(r.v)}, ${share(r.v)}',
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: ColoredBox(
                        color: bg,
                        child: OverflowBox(
                          alignment: Alignment.topLeft,
                          minWidth: math.max(0, w),
                          maxWidth: math.max(0, w),
                          minHeight: math.max(0, h),
                          maxHeight: math.max(0, h),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(children: [
                                  Container(
                                    width: 14,
                                    height: 14,
                                    decoration: BoxDecoration(
                                        color: ink.withOpacity(.9), borderRadius: BorderRadius.circular(4)),
                                    child: Icon(Icons.auto_awesome, size: 9, color: bg),
                                  ),
                                  if (showName) ...[
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(r.name.toUpperCase(),
                                          overflow: TextOverflow.ellipsis,
                                          maxLines: 1,
                                          style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w600,
                                              letterSpacing: .42,
                                              color: ink)),
                                    ),
                                  ],
                                ]),
                                if (!tiny)
                                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                                    Expanded(
                                      child: _CountUp(r.v, _mono(fs, ink).copyWith(height: .9), ms: 900),
                                    ),
                                    if (showPct)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                                        decoration: BoxDecoration(
                                            color: Colors.black.withOpacity(.8),
                                            borderRadius: BorderRadius.circular(6)),
                                        child: Text(share(r.v), style: _mono(10, Colors.white)),
                                      ),
                                  ]),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
          if (hv != null && byName.containsKey(hv.$1))
            _Tip(anchor: hv.$2, title: '${d.periods[p].label} · ${hv.$1}', rows: [
              (hv.$1, bentoMoney(byName[hv.$1]!.values[p]), byName[hv.$1]!.color ?? neutral),
              ('Share', share(byName[hv.$1]!.values[p]), null),
            ]),
        ]),
      );
    });
  }
}

/* ---------------- D: seasonality radar ---------------- */

/// A low-order Fourier fit keeps the lobes round and even.
class _Fourier {
  _Fourier(List<double> raw) : n = raw.length {
    final lo = raw.reduce(math.min), hi = raw.reduce(math.max), span = hi - lo == 0 ? 1.0 : hi - lo;
    final v = [for (final x in raw) .42 + (x - lo) / span * .58];
    final kMax = math.min(5, n ~/ 2);
    for (var k = 0; k <= kMax; k++) {
      var a = 0.0, b = 0.0;
      for (var i = 0; i < n; i++) {
        final th = i / n * math.pi * 2;
        a += v[i] * math.cos(k * th);
        b += v[i] * math.sin(k * th);
      }
      final m = k == 0 ? 1 : 2;
      co.add((a * m / n, b * m / n));
    }
  }

  final int n;
  final co = <(double, double)>[];

  double at(double th) {
    var r = 0.0;
    for (var k = 0; k < co.length; k++) {
      r += co[k].$1 * math.cos(k * th) + co[k].$2 * math.sin(k * th);
    }
    return r;
  }

  Offset point(double th, Offset c, double radius) {
    final v = math.max(.05, at(th)), a = -math.pi / 2 + th;
    return c + Offset(math.cos(a), math.sin(a)) * (radius * .2 + v * radius * .8);
  }
}

class _Radar extends StatefulWidget {
  const _Radar({required this.values, required this.axis, required this.year, required this.color});
  final List<double> values;
  final List<String> axis;
  final String year;
  final Color color;

  @override
  State<_Radar> createState() => _RadarState();
}

class _RadarState extends State<_Radar> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..forward();
  late List<double> _from = List.filled(widget.values.length, 1), _to = widget.values;
  int? _hover;

  List<double> _current() {
    final t = Curves.easeOutCubic.transform(_c.value);
    return [for (var i = 0; i < _to.length; i++) _from[i] + (_to[i] - _from[i]) * t];
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduce(context)) _c.value = 1;
  }

  @override
  void didUpdateWidget(_Radar old) {
    super.didUpdateWidget(old);
    if (!listEquals(old.values, widget.values)) {
      _from = _current();
      _to = widget.values;
      _hover = null;
      _c.forward(from: _reduce(context) ? 1 : 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, box) {
      final s = math.min(box.maxWidth, 420.0), r = s / 2 - 34, c = Offset(s / 2, s / 2), n = widget.values.length;
      final h = _hover;
      final hp = h == null ? null : _Fourier(widget.values).point(h / n * math.pi * 2, c, r);
      return Center(
        child: SizedBox(
          width: s,
          height: s,
          child: _Scrub(
            onAt: (o) {
              final d = o - c;
              var a = math.atan2(d.dy, d.dx) + math.pi / 2;
              if (a < 0) a += math.pi * 2;
              setState(() => _hover = d.distance < r * .2 ? null : (a / (math.pi * 2) * n).round() % n);
            },
            onClear: () => setState(() => _hover = null),
            child: Stack(children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _RadarPainter(
                    anim: _c,
                    values: _current,
                    axis: widget.axis,
                    color: widget.color,
                    border: cs.outlineVariant,
                    mutedFg: cs.onSurfaceVariant,
                    card: cs.surface,
                    hoverPoint: hp,
                  ),
                ),
              ),
              if (h != null && hp != null)
                _Tip(
                    anchor: hp,
                    title: '${widget.axis[h]} ${widget.year}',
                    rows: [('Spent', bentoMoney(widget.values[h]), widget.color)]),
            ]),
          ),
        ),
      );
    });
  }
}

class _RadarPainter extends CustomPainter {
  _RadarPainter({
    required this.anim,
    required this.values,
    required this.axis,
    required this.color,
    required this.border,
    required this.mutedFg,
    required this.card,
    required this.hoverPoint,
  }) : super(repaint: anim);

  final Animation<double> anim;
  final List<double> Function() values;
  final List<String> axis;
  final Color color, border, mutedFg, card;
  final Offset? hoverPoint;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width, r = s / 2 - 34, c = Offset(s / 2, s / 2), n = axis.length;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = border;
    for (final k in const [.33, .66, 1.0]) {
      canvas.drawCircle(c, r * k, line);
    }
    for (var i = 0; i < n; i++) {
      final a = -math.pi / 2 + i / n * math.pi * 2, dir = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(c + dir * r * .2, c + dir * r, line);
      final tp = TextPainter(text: TextSpan(text: axis[i], style: _mono(11, mutedFg)), textDirection: ui.TextDirection.ltr)
        ..layout();
      tp.paint(canvas, c + dir * (r + 18) - Offset(tp.width / 2, tp.height / 2));
    }

    final v = values();
    if (v.length == n && n > 0) {
      final f = _Fourier(v), path = Path();
      for (var j = 0; j <= 180; j++) {
        final p = f.point(j / 180 * math.pi * 2, c, r);
        j == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(
          path..close(),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..strokeJoin = StrokeJoin.round
            ..color = color);
    }

    canvas.drawCircle(c, r * .2, Paint()..color = card);
    canvas.drawCircle(c, r * .2, line);
    // little cube glyph in the hub
    final o = c - const Offset(11, 11);
    Offset q(double x, double y) => o + Offset(x, y);
    final cube = Path()
      ..addPolygon([q(11, 1.5), q(19.5, 6.5), q(19.5, 15.5), q(11, 20.5), q(2.5, 15.5), q(2.5, 6.5)], true)
      ..moveTo(q(11, 1.5).dx, q(11, 1.5).dy)
      ..lineTo(q(11, 20.5).dx, q(11, 20.5).dy)
      ..moveTo(q(2.5, 6.5).dx, q(2.5, 6.5).dy)
      ..lineTo(q(19.5, 15.5).dx, q(19.5, 15.5).dy)
      ..moveTo(q(19.5, 6.5).dx, q(19.5, 6.5).dy)
      ..lineTo(q(2.5, 15.5).dx, q(2.5, 15.5).dy);
    canvas.drawPath(
        cube,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..strokeJoin = StrokeJoin.round
          ..color = mutedFg);

    final hp = hoverPoint;
    if (hp != null) {
      canvas.drawCircle(hp, 4.5, Paint()..color = color);
      canvas.drawCircle(hp, 4.5, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = card);
    }
  }

  @override
  bool shouldRepaint(_RadarPainter old) => true;
}

/* ---------------- dotted page backdrop ---------------- */

class BentoBackdrop extends StatelessWidget {
  const BentoBackdrop({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _DotsPainter(Theme.of(context).colorScheme.onSurface.withOpacity(.07)), child: child);
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    for (var y = -1.0; y < size.height; y += 13) {
      for (var x = -6.0; x < size.width; x += 20) {
        canvas.drawCircle(Offset(x + 10, y + 6.5), 1.2, p);
      }
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => old.color != color;
}

/* ---------------- the bento ---------------- */

class AnalyticsBento extends StatefulWidget {
  const AnalyticsBento({
    super.key,
    required this.headline,
    required this.waves,
    required this.categories,
    required this.seasonality,
    this.initialPeriod = 0,
    this.credit = true,
  });

  final BentoHeadline headline;
  final BentoWaves waves;
  final BentoCategories categories;
  final BentoSeasonality seasonality;
  final int initialPeriod;

  /// The "design by vasnev.art" line under the grid.
  final bool credit;

  @override
  State<AnalyticsBento> createState() => _AnalyticsBentoState();
}

class _AnalyticsBentoState extends State<AnalyticsBento> with SingleTickerProviderStateMixin {
  late int _period = widget.initialPeriod;
  int _year = 0;
  late final _enter = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..forward();
  late final _in = [
    for (final ms in const [0, 75, 150, 200])
      CurvedAnimation(parent: _enter, curve: Interval(ms / 1200, (ms + 1000) / 1200, curve: _ease)),
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduce(context)) _enter.value = 1;
  }

  @override
  void didUpdateWidget(AnalyticsBento old) {
    super.didUpdateWidget(old);
    if (_year >= widget.seasonality.years.length) _year = 0;
  }

  @override
  void dispose() {
    for (final a in _in) {
      a.dispose();
    }
    _enter.dispose();
    super.dispose();
  }

  Widget _enterAt(int i, Widget child) => FadeTransition(
        opacity: _in[i],
        child: SlideTransition(
          position: Tween(begin: const Offset(0, .03), end: Offset.zero).animate(_in[i]),
          child: child,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    final revColors = dark ? const [Color(0xFF22D3EE), Color(0xFF3BF08C)] : const [Color(0xFF12B863), Color(0xFF12B863)];
    final radar = dark ? const Color(0xFF3BF08C) : const Color(0xFF12B863);
    final cs = Theme.of(context).colorScheme;

    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth, lg = w >= 1024, sm = w >= 640;
      final cards = [
        _enterAt(0, _headlineCard(sm, revColors)),
        _enterAt(1, _wavesCard(sm)),
        _enterAt(2, _categoriesCard(sm)),
        _enterAt(3, _seasonCard(sm, radar)),
      ];
      final credit = widget.credit
          ? Padding(
              padding: const EdgeInsets.only(top: 20),
              child: Align(
                alignment: Alignment.centerRight,
                child: Text('design by vasnev.art', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ),
            )
          : const SizedBox.shrink();
      if (!lg) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: 16), child: c),
          credit,
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 5, child: cards[0]),
          const SizedBox(width: 16),
          Expanded(flex: 7, child: cards[1]),
        ]),
        const SizedBox(height: 16),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 7, child: cards[2]),
          const SizedBox(width: 16),
          Expanded(flex: 5, child: cards[3]),
        ]),
        credit,
      ]);
    });
  }

  Widget _stats(bool sm, String label, Widget number, double? delta, String? note, [Widget? extra]) {
    final cs = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: TextStyle(fontSize: 13, letterSpacing: -.13, color: cs.onSurfaceVariant)),
      const SizedBox(height: 10),
      Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [number, _Delta(delta)]),
      if (note != null) ...[
        const SizedBox(height: 8),
        Text(note, style: TextStyle(fontSize: 13, letterSpacing: -.13, color: cs.onSurfaceVariant.withOpacity(.8))),
      ],
      if (extra != null) ...[const SizedBox(height: 14), extra],
    ]);
  }

  Widget _split(bool sm, Widget stats, Widget chart) => sm
      ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          stats,
          const SizedBox(width: 20),
          Expanded(child: SizedBox(height: 160, child: chart)),
        ])
      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          stats,
          const SizedBox(height: 20),
          SizedBox(height: 150, child: chart),
        ]);

  Widget _headlineCard(bool sm, List<Color> colors) {
    final h = widget.headline, cs = Theme.of(context).colorScheme;
    return _Card(
      sm: sm,
      label: h.label,
      child: _split(
        sm,
        _stats(sm, h.label, _CountUp(h.value, _mono(sm ? 44 : 38, cs.onSurface)), h.delta, h.note),
        _LineChart(series: h.series, caption: h.caption, colors: colors),
      ),
    );
  }

  Widget _wavesCard(bool sm) {
    final d = widget.waves, cs = Theme.of(context).colorScheme;
    Widget key(String text, Widget swatch) =>
        Row(mainAxisSize: MainAxisSize.min, children: [swatch, const SizedBox(width: 6), Text(text)]);
    Widget bar(List<Color> c) => Container(
        width: 14, height: 2, decoration: BoxDecoration(borderRadius: BorderRadius.circular(2), gradient: LinearGradient(colors: c)));
    final legend = DefaultTextStyle.merge(
      style: TextStyle(fontSize: 12, letterSpacing: -.12, color: cs.onSurfaceVariant),
      child: Wrap(spacing: 14, runSpacing: 6, children: [
        key(d.topLabel, bar(_topColors)),
        key(d.bottomLabel, bar(_bottomColors)),
        if (d.top.length > 1 || d.bottom.length > 1)
          key(d.priorLabel, bar([cs.onSurfaceVariant.withOpacity(.5), cs.onSurfaceVariant.withOpacity(.5)])),
      ]),
    );
    return _Card(
      sm: sm,
      label: d.label,
      child: _split(
        sm,
        _stats(sm, d.label, _CountUp(d.count.toDouble(), _mono(sm ? 44 : 38, cs.onSurface), format: (v) => _int.format(v.round())),
            d.delta, d.note, legend),
        _WavesChart(data: d),
      ),
    );
  }

  Widget _categoriesCard(bool sm) {
    final d = widget.categories, cs = Theme.of(context).colorScheme;
    final neutral = Color.lerp(cs.onSurfaceVariant, cs.surfaceContainerHighest, .55)!;
    final present = [for (final i in d.items) if (i.values.any((v) => v > 0)) i];
    final title = Text(d.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, letterSpacing: -.34));
    final legend = Wrap(spacing: 14, runSpacing: 6, children: [
      for (final i in present)
        Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: i.color ?? neutral, borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: 6),
          Text(i.name, style: TextStyle(fontSize: 12, letterSpacing: -.12, color: cs.onSurfaceVariant)),
        ]),
    ]);
    final emerald = _dark(context) ? const Color(0xFF34D399) : const Color(0xFF10B981);

    return _Card(
      sm: sm,
      label: d.title,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (sm)
          Row(children: [title, const SizedBox(width: 12), Expanded(child: Align(alignment: Alignment.centerRight, child: legend))])
        else ...[title, const SizedBox(height: 12), legend],
        const SizedBox(height: 10),
        Row(children: [
          for (var i = 0; i < d.periods.length; i++)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == _period,
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => setState(() => _period = i),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: i == _period ? emerald : cs.onSurfaceVariant.withOpacity(.6)),
                        ),
                        const SizedBox(width: 6),
                        Text(d.periods[i].label,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: -.13)),
                      ]),
                      const SizedBox(height: 6),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          _CountUp(d.periods[i].total, _mono(sm ? 28 : 20, cs.onSurface)),
                          if (sm) ...[const SizedBox(width: 6), _Delta(d.periods[i].delta, size: 12)],
                        ]),
                      ),
                      if (sm && d.periods[i].compare.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(d.periods[i].compare,
                            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant.withOpacity(.8))),
                      ],
                    ]),
                  ),
                ),
              ),
            ),
        ]),
        const SizedBox(height: 10),
        _Treemap(data: d, period: _period, height: sm ? 340 : 300),
        if (d.columns != null) ...[
          const SizedBox(height: 18),
          Row(children: [
            for (var i = 0; i < d.columns!.length; i++)
              Expanded(
                flex: i == 0 ? 4 : 5,
                child: Text(d.columns![i],
                    textAlign: i == 0 ? TextAlign.left : TextAlign.right,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: cs.onSurfaceVariant)),
              ),
          ]),
          const SizedBox(height: 8),
          for (final (label, values) in d.rows)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 11),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant))),
              child: Row(children: [
                Expanded(
                    flex: 4,
                    child: Text(label, style: TextStyle(fontSize: 14, letterSpacing: -.14, color: cs.onSurfaceVariant))),
                for (final v in values)
                  Expanded(
                    flex: 5,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: FittedBox(fit: BoxFit.scaleDown, child: Text(v, style: _mono(13, cs.onSurface))),
                    ),
                  ),
              ]),
            ),
        ],
      ]),
    );
  }

  Widget _seasonCard(bool sm, Color radar) {
    final d = widget.seasonality, cs = Theme.of(context).colorScheme;
    final title = Text(d.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, letterSpacing: -.34));
    if (d.years.isEmpty) {
      return _Card(
        sm: sm,
        label: d.title,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          title,
          const SizedBox(height: 40),
          Center(child: Text('No expenses yet', style: TextStyle(fontSize: 15, color: cs.onSurfaceVariant))),
          const SizedBox(height: 40),
        ]),
      );
    }
    final y = d.years[_year.clamp(0, d.years.length - 1)];
    return _Card(
      sm: sm,
      label: d.title,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 12,
          children: [
            title,
            _Segmented(items: [for (final y in d.years) y.label], value: _year, onChanged: (i) => setState(() => _year = i)),
          ],
        ),
        const SizedBox(height: 6),
        _Radar(values: y.values, axis: d.axis, year: y.label, color: radar),
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < y.stats.length; i++) ...[
            if (i > 0) const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(y.stats[i].label, style: TextStyle(fontSize: 13, letterSpacing: -.13, color: cs.onSurfaceVariant)),
                const SizedBox(height: 6),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: _CountUp(y.stats[i].value, _mono(sm ? 30 : 26, cs.onSurface)),
                ),
                const SizedBox(height: 6),
                Row(children: [
                  _Delta(y.stats[i].delta, size: 12),
                  if (y.stats[i].delta != null) const SizedBox(width: 6),
                  Flexible(
                    child: Text(y.stats[i].note,
                        overflow: TextOverflow.ellipsis,
                        style: _mono(12, cs.onSurfaceVariant.withOpacity(.8)).copyWith(height: 1.2)),
                  ),
                ]),
              ]),
            ),
          ],
        ]),
        const SizedBox(height: 14),
        for (final (label, value) in y.rows)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 11),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant))),
            child: Row(children: [
              Expanded(child: Text(label, style: TextStyle(fontSize: 14, letterSpacing: -.14, color: cs.onSurfaceVariant))),
              Text(value, style: _mono(14, cs.onSurface)),
            ]),
          ),
      ]),
    );
  }
}
