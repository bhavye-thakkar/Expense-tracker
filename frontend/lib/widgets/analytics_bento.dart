import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../theme.dart';
import 'motion.dart';
import '../utils/prefs.dart';

/* ------------------------------------------------------------------ */
/*  Analytics Bento: Flutter port of the vasnev.art React component,   */
/*  restyled as WristCraft-style color blocks. Four cards (line,       */
/*  mirrored waves, treemap, seasonality radar). CustomPaint only, no  */
/*  chart library. Each card scopes a ColorScheme to its block color,  */
/*  so charts inside draw in the block's ink.                          */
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
  const BentoItem(this.name, this.values, {this.color});
  final String name;

  /// one value per period, same order as `BentoCategories.periods`
  final List<double> values;
  final Color? color; // null = neutral tile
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
final _int = NumberFormat.decimalPattern('en_US');
String bentoMoney(double v) => money(v);

bool _reduce(BuildContext c) => MediaQuery.maybeDisableAnimationsOf(c) ?? false;

TextStyle _num(double size, Color color) => TextStyle(
      fontFamily: 'monospace',
      fontSize: size,
      fontWeight: FontWeight.w700,
      color: color,
      height: 1,
      letterSpacing: -0.03 * size,
      fontFeatures: const [ui.FontFeature.tabularFigures()],
    );

/// Smooth path through points left to right: monotone cubic (Steffen, like d3's curveMonotoneX). Unlike
/// catmull-rom it never bends past its neighbours, so a running total can't dip below 0 before a big jump.
Path smoothPath(List<Offset> p) {
  final path = Path();
  if (p.length < 2) return path;
  final n = p.length;
  double slope(int i) {
    final h = p[i + 1].dx - p[i].dx;
    return h == 0 ? 0 : (p[i + 1].dy - p[i].dy) / h;
  }

  final m = List<double>.generate(n, (i) {
    if (i == 0) return slope(0);
    if (i == n - 1) return slope(n - 2);
    final s0 = slope(i - 1), s1 = slope(i), h0 = p[i].dx - p[i - 1].dx, h1 = p[i + 1].dx - p[i].dx;
    if (s0 * s1 <= 0 || h0 + h1 == 0) return 0; // a peak, valley or flat spot: level tangent
    final mid = (s0 * h1 + s1 * h0) / (h0 + h1);
    return 2 * s0.sign * math.min(math.min(s0.abs(), s1.abs()), mid.abs() / 2);
  });
  path.moveTo(p[0].dx, p[0].dy);
  for (var i = 0; i < n - 1; i++) {
    final d = (p[i + 1].dx - p[i].dx) / 3;
    path.cubicTo(p[i].dx + d, p[i].dy + m[i] * d, p[i + 1].dx - d, p[i + 1].dy - m[i + 1] * d, p[i + 1].dx, p[i + 1].dy);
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

/// Arrow + percent vs the previous period, in the block's ink.
class _Delta extends StatelessWidget {
  const _Delta(this.pct, {this.size = 14});
  final double? pct;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = pct;
    if (p == null || !p.isFinite) return const SizedBox.shrink();
    return Text('${p > 0 ? '\u2191' : '\u2193'} ${p.abs().toStringAsFixed(1)}%',
        style: _num(size, Theme.of(context).colorScheme.onSurface).copyWith(fontWeight: FontWeight.w600));
  }
}

/// A color block. Inside it, onSurface is the block's ink and primary is [accent] (default: ink).
class _Card extends StatelessWidget {
  const _Card({required this.builder, required this.sm, required this.label, required this.color, this.accent});
  final Widget Function(ColorScheme cs) builder;
  final bool sm;
  final String label;
  final Color color;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context), b = Bento.of(context), solid = color == blockLime;
    final ink = solid ? Bento.ink : b.fg, fill = solid ? blockLime : b.tile;
    final cs = base.colorScheme.copyWith(
      surface: fill,
      onSurface: ink,
      onSurfaceVariant: ink.withOpacity(.7),
      outlineVariant: ink.withOpacity(.16),
      surfaceContainerHighest: ink.withOpacity(.05),
      primary: solid ? (accent ?? ink) : b.accent,
    );
    return Semantics(
      container: true,
      label: label,
      child: Theme(
        data: base.copyWith(colorScheme: cs),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: ink),
          child: Pressable(
            scale: .985,
            child: Container(
              padding: EdgeInsets.all(sm ? 24 : 20),
            decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(26),
                border: solid ? null : Border.all(color: b.line)),
              child: Builder(builder: (context) => builder(Theme.of(context).colorScheme)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Icon ring + title, the header of every card.
class _Header extends StatelessWidget {
  const _Header(this.icon, this.title);
  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) => Row(children: [
        IconRing(icon),
        const SizedBox(width: 12),
        Expanded(
          child: Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -.3)),
        ),
      ]);
}

/// Rounded, tinted well the line and wave charts sit in.
class _Well extends StatelessWidget {
  const _Well({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // RepaintBoundary: a chart's draw/hover animation repaints only the chart, not the whole page
    return RepaintBoundary(
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: child,
      ),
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
          onTapDown: (d) {
            HapticFeedback.selectionClick();
            onAt(d.localPosition);
          },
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
    return Positioned.fill(
      child: IgnorePointer(
        child: CustomSingleChildLayout(
          delegate: _TipLayout(anchor),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: blockBlack,
              borderRadius: BorderRadius.circular(12),
            ),
            child: IntrinsicWidth(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                Text(title, style: const TextStyle(fontSize: 12, color: Colors.white70)),
                const SizedBox(height: 4),
                for (final (label, value, color) in rows)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(children: [
                      if (color != null) ...[
                        Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                        const SizedBox(width: 6),
                      ],
                      Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
                      const Spacer(),
                      const SizedBox(width: 12),
                      Text(value, style: _num(12, Colors.white)),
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
  // 2500 -> "2.5K", 5000 -> "5K"
  String compact(double x) => x >= 1000
      ? '${(x / 1000).toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '')}K'
      : x.toStringAsFixed(step < 1 ? 2 : (x == x.roundToDouble() ? 0 : 1));
}

class _LineChart extends StatefulWidget {
  const _LineChart({required this.series, this.caption});
  final List<BentoPoint> series;
  final String? caption;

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
                    color: cs.primary,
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
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ),
            if (h != null)
              _Tip(
                  anchor: geo.pts[h],
                  title: widget.series[h].label,
                  rows: [('Spent', bentoMoney(vals[h]), cs.primary)]),
          ]),
        );
      }),
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter({
    required this.geo,
    required this.color,
    required this.draw,
    required this.hover,
    required this.border,
    required this.mutedFg,
    required this.card,
  }) : super(repaint: draw);

  final _LineGeo geo;
  final Color color;
  final Animation<double> draw;
  final int? hover;
  final Color border, mutedFg, card;

  void _dot(Canvas c, Offset p) {
    c.drawCircle(p, 4.5, Paint()..color = color);
    c.drawCircle(p, 4.5, Paint()
      ..color = card
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = border
      ..strokeWidth = 1;
    for (final v in geo.ticks) {
      final y = geo.y(v);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
      final tp = TextPainter(
          text: TextSpan(text: geo.compact(v), style: _num(10, mutedFg)), textDirection: ui.TextDirection.ltr)
        ..layout();
      tp.paint(canvas, Offset(size.width - 10 - tp.width, y - 5 - tp.height));
    }

    final pts = geo.pts, line = smoothPath(pts);
    final area = Path.from(line)
      ..lineTo(pts.last.dx, size.height)
      ..lineTo(pts.first.dx, size.height)
      ..close();
    canvas.drawPath(area, Paint()..color = color.withOpacity(.08));

    var drawn = line;
    if (draw.value < 1) {
      drawn = Path();
      for (final m in line.computeMetrics()) {
        drawn.addPath(m.extractPath(0, m.length * draw.value), Offset.zero);
      }
    }
    canvas.drawPath(
        drawn,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round // round corners: no spiky joins on steep segments
          ..strokeCap = StrokeCap.round
          ..color = color);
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
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300))..forward();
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
                  grow: CurvedAnimation(parent: _c, curve: Curves.easeOutCubic),
                  hover: h,
                  top: cs.primary,
                  bottom: cs.onSurface,
                  border: cs.outlineVariant,
                  mutedFg: cs.onSurfaceVariant,
                ),
              ),
            ),
            if (h != null)
              _Tip(anchor: Offset(x(h), 12), title: '${d.axis[h]} · ${d.currentLabel}', rows: [
                (d.topLabel, bentoMoney(d.top[0][h]), cs.primary),
                (d.bottomLabel, bentoMoney(d.bottom[0][h]), cs.onSurface),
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
    required this.grow,
    required this.hover,
    required this.top,
    required this.bottom,
    required this.border,
    required this.mutedFg,
  }) : super(repaint: grow);

  final BentoWaves data;
  final Animation<double> grow;
  final int? hover;
  final Color top, bottom, border, mutedFg;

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

    void wave(List<double> a, double dir, int k, Color color) {
      final pts = [for (var i = 0; i < n; i++) Offset(x(i), mid + dir * (3 + a[i] / mx * amp * grow.value))];
      canvas.drawPath(
          smoothPath(pts),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = k == 0 ? 2 : 1
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round
            ..color = color.withOpacity(k == 0 ? 1 : (k == 1 ? .45 : .25)));
    }

    // priors first so the current period sits on top
    for (var k = data.top.length - 1; k >= 0; k--) {
      wave(data.top[k], -1, k, top);
    }
    for (var k = data.bottom.length - 1; k >= 0; k--) {
      wave(data.bottom[k], 1, k, bottom);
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
              style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant)),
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
              final ink = item.color == null ? cs.onSurface : inkOn(bg);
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
                  onTapDown: (e) {
                    HapticFeedback.selectionClick();
                    setState(() => _hover = hv?.$1 == r.name ? null : (r.name, Offset(r.x, r.y) + e.localPosition));
                  },
                  child: Semantics(
                    label: '${r.name}, ${bentoMoney(r.v)}, ${share(r.v)}',
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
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
                                showName
                                    ? Text(r.name,
                                        overflow: TextOverflow.ellipsis,
                                        maxLines: 1,
                                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: ink))
                                    : const SizedBox.shrink(),
                                if (!tiny)
                                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                                    Expanded(
                                      child: _CountUp(r.v, _num(fs, ink).copyWith(height: .9), ms: 900),
                                    ),
                                    if (showPct)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        decoration: const ShapeDecoration(color: blockBlack, shape: StadiumBorder()),
                                        child: Text(share(r.v), style: _num(10, Colors.white)),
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
      final tp = TextPainter(text: TextSpan(text: axis[i], style: _num(11, mutedFg)), textDirection: ui.TextDirection.ltr)
        ..layout();
      tp.paint(canvas, c + dir * (r + 18) - Offset(tp.width / 2, tp.height / 2));
    }

    final v = values();
    if (v.length == n && n > 0) {
      final f = _Fourier(v), path = Path();
      for (var j = 0; j <= 360; j++) {
        final p = f.point(j / 360 * math.pi * 2, c, r); // 360 steps: no visible facets on the curve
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

  /// The "layout by vasnev.art" line under the grid.
  final bool credit;

  @override
  State<AnalyticsBento> createState() => _AnalyticsBentoState();
}

class _AnalyticsBentoState extends State<AnalyticsBento> with SingleTickerProviderStateMixin {
  late int _period = widget.initialPeriod;
  int _year = 0;
  late final _enter = AnimationController(vsync: this, duration: const Duration(milliseconds: 1000))..forward();
  late final _in = [
    for (final ms in const [0, 60, 120, 180])
      CurvedAnimation(parent: _enter, curve: Interval(ms / 1000, (ms + 800) / 1000, curve: _ease)),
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
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth, lg = w >= 1024, sm = w >= 640;
      const gap = 12.0;
      final cards = [
        _enterAt(0, _headlineCard(sm)),
        _enterAt(1, _wavesCard(sm)),
        _enterAt(2, _categoriesCard(sm, cs.surfaceContainerHighest)),
        _enterAt(3, _seasonCard(sm)),
      ];
      final credit = widget.credit
          ? Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Center(
                child: Text('Layout by vasnev.art', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ),
            )
          : const SizedBox.shrink();
      if (!lg) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: gap), child: c),
          credit,
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 5, child: cards[0]),
          const SizedBox(width: gap),
          Expanded(flex: 7, child: cards[1]),
        ]),
        const SizedBox(height: gap),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 7, child: cards[2]),
          const SizedBox(width: gap),
          Expanded(flex: 5, child: cards[3]),
        ]),
        credit,
      ]);
    });
  }

  /// Big number + delta, an optional note, an optional extra (legend).
  Widget _stats(ColorScheme cs, bool sm, Widget number, double? delta, String? note, [Widget? extra]) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            number,
            const SizedBox(width: 10),
            _Delta(delta),
          ]),
        ),
        if (note != null) ...[
          const SizedBox(height: 8),
          Text(note, style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant)),
        ],
        if (extra != null) ...[const SizedBox(height: 12), extra],
      ]);

  Widget _split(bool sm, Widget header, Widget stats, Widget chart) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: 20),
          if (sm)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              stats,
              const SizedBox(width: 20),
              Expanded(child: SizedBox(height: 160, child: chart)),
            ])
          else ...[
            stats,
            const SizedBox(height: 16),
            SizedBox(height: 150, child: chart),
          ],
        ],
      );

  Widget _headlineCard(bool sm) {
    final h = widget.headline;
    return _Card(
      sm: sm,
      label: h.label,
      color: blockIndigo,
      builder: (cs) => _split(
        sm,
        _Header(Icons.trending_up_rounded, h.label),
        _stats(cs, sm, _CountUp(h.value, _num(sm ? 44 : 36, cs.onSurface)), h.delta, h.note),
        _LineChart(series: h.series, caption: h.caption),
      ),
    );
  }

  Widget _wavesCard(bool sm) {
    final d = widget.waves;
    return _Card(
      sm: sm,
      label: d.label,
      color: blockForest,
      accent: blockLime,
      builder: (cs) {
        Widget key(String text, Color c) => Row(mainAxisSize: MainAxisSize.min, children: [
              Container(width: 14, height: 3, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2))),
              const SizedBox(width: 6),
              Text(text),
            ]);
        final legend = DefaultTextStyle.merge(
          style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
          child: Wrap(spacing: 14, runSpacing: 6, children: [
            key(d.topLabel, cs.primary),
            key(d.bottomLabel, cs.onSurface),
            if (d.top.length > 1 || d.bottom.length > 1) key(d.priorLabel, cs.onSurface.withOpacity(.35)),
          ]),
        );
        return _split(
          sm,
          _Header(Icons.calendar_view_week_outlined, d.label),
          _stats(cs, sm, _CountUp(d.count.toDouble(), _num(sm ? 44 : 36, cs.onSurface), format: (v) => _int.format(v.round())),
              d.delta, d.note, legend),
          _WavesChart(data: d),
        );
      },
    );
  }

  Widget _categoriesCard(bool sm, Color color) {
    final d = widget.categories;
    final present = [for (final i in d.items) if (i.values.any((v) => v > 0)) i];
    return _Card(
      sm: sm,
      label: d.title,
      color: color,
      builder: (cs) {
        final neutral = Color.lerp(cs.onSurfaceVariant, cs.surface, .55)!;
        final p = d.periods.isEmpty ? null : d.periods[_period.clamp(0, d.periods.length - 1)];
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _Header(Icons.donut_small_outlined, d.title),
          const SizedBox(height: 16),
          Pills(
            items: [for (final p in d.periods) p.label],
            value: _period,
            onChanged: (i) => setState(() => _period = i),
          ),
          if (p != null) ...[
            const SizedBox(height: 20),
            _stats(cs, sm, _CountUp(p.total, _num(sm ? 36 : 32, cs.onSurface)), p.delta, p.compare.isEmpty ? null : p.compare),
          ],
          const SizedBox(height: 16),
          _Treemap(data: d, period: _period, height: sm ? 340 : 280),
          if (present.isNotEmpty) ...[
            const SizedBox(height: 16),
            Wrap(spacing: 14, runSpacing: 8, children: [
              for (final i in present)
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(color: i.color ?? neutral, shape: BoxShape.circle)),
                  const SizedBox(width: 6),
                  Text(i.name, style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                ]),
            ]),
          ],
          if (d.columns != null) ...[
            const SizedBox(height: 20),
            Row(children: [
              for (var i = 0; i < d.columns!.length; i++)
                Expanded(
                  flex: i == 0 ? 4 : 5,
                  child: Text(d.columns![i],
                      textAlign: i == 0 ? TextAlign.left : TextAlign.right,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
                ),
            ]),
            const SizedBox(height: 8),
            for (final (label, values) in d.rows)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant))),
                child: Row(children: [
                  Expanded(flex: 4, child: Text(label, style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant))),
                  for (final v in values)
                    Expanded(
                      flex: 5,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: FittedBox(fit: BoxFit.scaleDown, child: Text(v, style: _num(14, cs.onSurface))),
                        ),
                      ),
                    ),
                ]),
              ),
          ],
        ]);
      },
    );
  }

  Widget _seasonCard(bool sm) {
    final d = widget.seasonality;
    return _Card(
      sm: sm,
      label: d.title,
      color: blockLime,
      builder: (cs) {
        final header = _Header(Icons.calendar_month_outlined, d.title);
        if (d.years.isEmpty) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            header,
            const SizedBox(height: 40),
            Center(child: Text('No expenses yet', style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant))),
            const SizedBox(height: 40),
          ]);
        }
        final y = d.years[_year.clamp(0, d.years.length - 1)];
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          header,
          const SizedBox(height: 16),
          Pills(items: [for (final y in d.years) y.label], value: _year, onChanged: (i) => setState(() => _year = i)),
          const SizedBox(height: 8),
          _Radar(values: y.values, axis: d.axis, year: y.label, color: cs.onSurface),
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var i = 0; i < y.stats.length; i++) ...[
              if (i > 0) const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(y.stats[i].label, style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                  const SizedBox(height: 6),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: _CountUp(y.stats[i].value, _num(sm ? 30 : 24, cs.onSurface)),
                  ),
                  const SizedBox(height: 6),
                  Row(children: [
                    _Delta(y.stats[i].delta, size: 12),
                    if (y.stats[i].delta != null) const SizedBox(width: 6),
                    Flexible(
                      child: Text(y.stats[i].note,
                          overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    ),
                  ]),
                ]),
              ),
            ],
          ]),
          const SizedBox(height: 16),
          for (final (label, value) in y.rows)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant))),
              child: Row(children: [
                Expanded(child: Text(label, style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant))),
                Text(value, style: _num(14, cs.onSurface)),
              ]),
            ),
        ]);
      },
    );
  }
}
