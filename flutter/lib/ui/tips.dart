// One-time tips, as the desktop's (renderer.js "Feature tips"): a bubble at a
// control the first time it matters. Each is a TipTarget around the control
// plus a markTipSeen wherever the feature itself is used, so someone who
// already uses it is never told. Every bubble has "Turn off tips"; Settings,
// About turns them back on and forgets what was seen. Stored as the desktop
// stores them (`tips`, core/settings.dart), so a switch keeps what was seen.
//
// One at a time, and none within 90 s of the last, so tips never pile up.
//
// The bubble is a plain OverlayEntry in the root Overlay, not an OverlayPortal.
// A portal grafts its child's semantics onto the control as a "traversal
// child", and a control inside a button merges that parent away: the macOS
// and Windows engines then reject every update with "will not be in the tree
// and is not the new root", twice a second while the bubble follows its
// control. As an entry the bubble is an ordinary node of the Overlay.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:cascade/core/settings.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/widgets.dart';

const tipQuiet = Duration(seconds: 90);

String? _shown;
DateTime _quietUntil = DateTime.fromMillisecondsSinceEpoch(0);

/// The short pass after the first-run setup (the desktop's tip tour): its
/// first stop waits for this.
final tipTourReady = ValueNotifier(false);

/// ⌘K on a Mac, Ctrl+K elsewhere.
String get searchKeyLabel => Platform.isMacOS ? '⌘K' : 'Ctrl+K';

@visibleForTesting
void resetTipsForTest() {
  _shown = null;
  _quietUntil = DateTime.fromMillisecondsSinceEpoch(0);
  tipTourReady.value = false;
}

class TipTarget extends StatefulWidget {
  const TipTarget({super.key, required this.tip, required this.text, required this.child, this.when = true, this.onHover = false, this.chained = false});

  /// The desktop's key for this tip.
  final String tip;
  final String text;
  final Widget child;

  /// The moment it matters: shown (once) when this turns true.
  final bool when;

  /// Shown only after the pointer rests on [child] (a song row).
  final bool onHover;

  /// The next stop of the tip tour: shown right after the last tip closes,
  /// not 90 s later.
  final bool chained;

  @override
  State<TipTarget> createState() => _TipTargetState();
}

class _TipTargetState extends State<TipTarget> {
  OverlayEntry? _entry;
  final _anchor = GlobalKey();
  Timer? _wait, _follow;
  Settings? _settings;
  bool get _mine => _entry != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // No player above it (a widget test of the control alone): no tips.
    final s = PlayerScope.maybeRead(context)?.settings;
    if (s != _settings) {
      _settings?.removeListener(_changed);
      _settings = s?..addListener(_changed);
    }
    if (!widget.onHover) _soon(const Duration(milliseconds: 300));
  }

  @override
  void didUpdateWidget(TipTarget old) {
    super.didUpdateWidget(old);
    if (widget.when && !old.when && !widget.onHover) _soon(const Duration(milliseconds: 300));
    // After this frame: an overlay can't be hidden while the tree is building.
    if (!widget.when && _mine) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.when) _hide();
      });
    }
  }

  void _soon(Duration d) {
    _wait?.cancel();
    if (widget.when) _wait = Timer(d, _try);
  }

  void _try() {
    final s = _settings;
    if (!mounted || !widget.when || s == null || s.tipsOff || s.tipSeen(widget.tip) || _shown != null) return;
    if (!widget.chained && DateTime.now().isBefore(_quietUntil)) return;
    if (_rect() == null) return;
    _shown = widget.tip;
    _quietUntil = DateTime.now().add(tipQuiet);
    final entry = _entry = OverlayEntry(builder: _bubble);
    Overlay.of(context, rootOverlay: true).insert(entry);
    // Polled, as the desktop's: follows a control that moved, and lets go of
    // one that went away.
    _follow = Timer.periodic(const Duration(milliseconds: 500), (_) => _rect() == null ? _hide() : entry.markNeedsBuild());
    setState(() {});
  }

  /// Where the control is on screen, or null when it is not showing.
  Rect? _rect() {
    final box = _anchor.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) return null;
    if (!TickerMode.valuesOf(_anchor.currentContext!).enabled) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  void _changed() {
    final s = _settings!;
    if (_mine && (s.tipsOff || s.tipSeen(widget.tip))) _hide();
  }

  void _hide() {
    _follow?.cancel();
    if (_mine) {
      _entry!.remove();
      _entry!.dispose();
      _entry = null;
      _shown = null;
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _wait?.cancel();
    _follow?.cancel();
    if (_mine) {
      _entry!.remove();
      _entry!.dispose();
      _entry = null;
      _shown = null;
    }
    _settings?.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The bubble reads this widget's text and the control's place: rebuild it with this.
    // Not if it closed this frame: a disposed entry counts as mounted until the Overlay rebuilds.
    if (_entry case final e?) WidgetsBinding.instance.addPostFrameCallback((_) => _entry == e ? e.markNeedsBuild() : null);
    return KeyedSubtree(
      key: _anchor,
      child: widget.onHover
          ? MouseRegion(onEnter: (_) => _soon(const Duration(milliseconds: 700)), onExit: (_) => _wait?.cancel(), child: widget.child)
          : widget.child,
    );
  }

  Widget _bubble(BuildContext context) {
    final r = _rect();
    if (r == null) return const SizedBox.shrink();
    final screen = MediaQuery.sizeOf(context);
    const width = 280.0, gap = 10.0;
    final above = r.bottom + 120 > screen.height;
    final left = (r.center.dx - width / 2).clamp(8.0, screen.width - width - 8);
    final s = _settings!;
    return Positioned(
      left: left,
      top: above ? null : r.bottom + gap,
      bottom: above ? screen.height - r.top + gap : null,
      width: width,
      child: Semantics(
        liveRegion: true,
        container: true,
        child: Material(
          color: K.panel,
          elevation: 8,
          shadowColor: Colors.black54,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: K.line),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(widget.text, style: ts(12.5, h: 1.4)),
                const SizedBox(height: 6),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  overflowAlignment: OverflowBarAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => s.setTipsOff(true),
                      child: Text('Turn off tips', style: ts(12, c: K.text3)),
                    ),
                    TextButton(
                      onPressed: () => s.markTipSeen(widget.tip),
                      child: Text(
                        'Got it',
                        style: ts(12, w: FontWeight.w600, c: K.accent),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
