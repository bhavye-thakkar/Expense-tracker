import 'dart:math' as math;

import 'package:flutter/material.dart';

bool _reduceMotion(BuildContext context) => MediaQuery.maybeOf(context)?.disableAnimations ?? false;

/// Fades and floats its child up into place the first time it's shown.
/// Widgets that appear in the same frame (a screen opening) cascade in one after another.
class Entrance extends StatefulWidget {
  const Entrance({super.key, required this.child, this.offset = 18});
  final Widget child;
  final double offset; // how far below its spot it starts, in px

  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance> with SingleTickerProviderStateMixin {
  static const _step = 60, _run = 480, _maxSteps = 8; // ms per cascade step, ms per item, cap
  static int _slot = 0;
  static bool _resetQueued = false;

  AnimationController? _c;
  Animation<double>? _t;

  static int _takeSlot() {
    if (!_resetQueued) {
      _resetQueued = true; // next frame starts a new cascade
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _slot = 0;
        _resetQueued = false;
      });
    }
    return math.min(_slot++, _maxSteps);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c != null || _reduceMotion(context)) return;
    final delay = _takeSlot() * _step;
    final c = AnimationController(vsync: this, duration: Duration(milliseconds: delay + _run));
    _t = CurvedAnimation(parent: c, curve: Interval(delay / (delay + _run), 1, curve: Curves.easeOutCubic));
    _c = c..forward();
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = _t;
    if (t == null) return widget.child; // reduced motion
    // FadeTransition fades in the render layer (no rebuilds); only the small Transform rebuilds per frame.
    return FadeTransition(
      opacity: t,
      child: AnimatedBuilder(
        animation: t,
        builder: (_, child) => Transform.translate(offset: Offset(0, widget.offset * (1 - t.value)), child: child),
        child: widget.child,
      ),
    );
  }
}

/// Sinks slightly under the finger and springs back, for anything tappable.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.scale = .96});
  final Widget child;
  final double scale;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;
  Offset? _start;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    if (_reduceMotion(context)) return widget.child;
    return Listener(
      onPointerDown: (e) {
        _start = e.position;
        _set(true);
      },
      // a scroll that started on the card shouldn't leave it pressed
      onPointerMove: (e) {
        if (_start != null && (e.position - _start!).distance > 12) _set(false);
      },
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: Duration(milliseconds: _down ? 90 : 260),
        curve: _down ? Curves.easeOut : Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}
