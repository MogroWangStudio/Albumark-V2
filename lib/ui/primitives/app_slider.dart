// 滑杆：对应 V1 的 ui/AppSlider.vue。
//
// 凹槽轨道 + 强调色填充，拇指悬停 / 按下放大并带光晕；数值可按住横向拖动微调、
// 双击键入；给了 defaultValue 时，数值偏离归位值会显示行内复位按钮。

import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/i18n/i18n.dart';
import '../../core/theme/scale.dart';
import '../../core/theme/tokens.dart';
import '../icons.dart';
import 'pressable.dart';

const double _thumbSize = 18;
const double _trackHeight = 24;
const double _grooveHeight = 6;

class AppSlider extends StatefulWidget {
  const AppSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 100,
    this.step = 1,
    this.label = '',
    this.icon,
    this.format,
    this.disabled = false,
    this.title = '双击复位',
    this.defaultValue,
    this.bend = 0,
    this.onReset,
  });

  final double value;
  final ValueChanged<double> onChanged;
  final double min;
  final double max;
  final double step;
  final String label;
  final IconData? icon;
  final String Function(double value)? format;
  final bool disabled;
  final String title;

  /// 归位值：提供后，数值偏离它时显示行内重置按钮
  final double? defaultValue;

  /// 中段细腻度：0 = 轨道与数值线性对应；> 0 时按幂曲线压缩两端
  final double bend;

  final VoidCallback? onReset;

  @override
  State<AppSlider> createState() => _AppSliderState();
}

class _AppSliderState extends State<AppSlider> {
  final _trackFocus = FocusNode();
  final _editController = TextEditingController();

  bool _trackHovered = false;
  bool _dragging = false;
  bool _focused = false;
  bool _valHovered = false;
  bool _scrubbing = false;
  bool _editing = false;

  double _trackWidth = 0;
  bool _trackDown = false;
  double _downX = 0;
  double _grabFrac = 0;
  bool _grabbed = false;
  bool _trackActive = false;

  bool _scrubDown = false;
  double _scrubStartX = 0;
  double _scrubStartValue = 0;
  bool _scrubActive = false;

  @override
  void dispose() {
    _trackFocus.dispose();
    _editController.dispose();
    super.dispose();
  }

  /* ---------- 轨道映射：默认线性；bend > 0 时中段细腻 ---------- */

  bool get _bent => widget.bend > 0;

  double get _bendK => _bent ? 1 / (1 + widget.bend) : 1;

  double get _bendMid => (widget.min + widget.max) / 2;

  double get _bendHalf => math.max(1e-9, (widget.max - widget.min) / 2);

  /// 数值 → 轨道位置（0–1）
  double _toTrack(double v) {
    final span = widget.max - widget.min;
    if (span == 0) return 0;
    if (!_bent) return (v - widget.min) / span;
    final u = ((v - _bendMid) / _bendHalf).clamp(-1.0, 1.0);
    return 0.5 + 0.5 * (u < 0 ? -1 : 1) * math.pow(u.abs(), _bendK);
  }

  /// 轨道位置（0–1）→ 数值
  double _fromTrack(double p) {
    if (!_bent) return widget.min + p * (widget.max - widget.min);
    final t = p.clamp(0.0, 1.0) * 2 - 1;
    return _bendMid +
        (t < 0 ? -1 : 1) * math.pow(t.abs(), 1 / _bendK) * _bendHalf;
  }

  double _quantize(double v) {
    var n = v.clamp(widget.min, widget.max).toDouble();
    if (widget.step > 0) {
      n = (n - widget.min) / widget.step;
      n = n.roundToDouble() * widget.step + widget.min;
      n = double.parse(n.toStringAsFixed(4));
    }
    return n;
  }

  void _emit(double v) {
    if (v == widget.value) return;
    widget.onChanged(v);
  }

  /* ---------- 轨道指针：拇指上按下则 1:1 跟手，其余位置鼠标直接跳值、触屏拖动才吸附 ---------- */

  double get _travel => math.max(1, _trackWidth - _thumbSize);

  double _fracAt(double x) => ((x - _thumbSize / 2) / _travel).clamp(0.0, 1.0);

  void _onTrackDown(PointerDownEvent e) {
    if (widget.disabled) return;
    _trackDown = true;
    _downX = e.localPosition.dx;
    _grabFrac = _toTrack(widget.value);
    final thumbX = _thumbSize / 2 + _grabFrac * _travel;
    _grabbed = (e.localPosition.dx - thumbX).abs() <= _thumbSize / 2 + 4;
    _trackActive = false;
    if (!_trackFocus.hasFocus) _trackFocus.requestFocus();
    // 鼠标：点哪跳哪（与原生 range 一致）；触屏：轻点不跳，拖动才吸附
    if (e.kind == PointerDeviceKind.mouse && !_grabbed) {
      _trackActive = true;
      _emit(_quantize(_fromTrack(_fracAt(_downX))));
      setState(() => _dragging = true);
    }
  }

  void _onTrackMove(PointerMoveEvent e) {
    if (widget.disabled || !_trackDown) return;
    final dx = e.localPosition.dx - _downX;
    if (!_trackActive) {
      // 约 6px 的滞回：确认拖动意图才起效
      if (dx.abs() < 6) return;
      _trackActive = true;
      setState(() => _dragging = true);
    }
    final next = _grabbed
        ? _fromTrack(_grabFrac + dx / _travel)
        : _fromTrack(_fracAt(e.localPosition.dx));
    _emit(_quantize(next));
  }

  void _onTrackUp(PointerEvent e) {
    if (!_trackDown) return;
    _trackDown = false;
    _trackActive = false;
    if (_dragging) setState(() => _dragging = false);
  }

  KeyEventResult _onTrackKey(FocusNode node, KeyEvent event) {
    if (widget.disabled || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final step = widget.step > 0 ? widget.step : 1;
    final delta = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowDown => -step,
      LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.arrowUp => step,
      LogicalKeyboardKey.pageDown => -step * 10,
      LogicalKeyboardKey.pageUp => step * 10,
      _ => null,
    };
    if (delta == null) return KeyEventResult.ignored;
    _emit(_quantize(widget.value + delta));
    return KeyEventResult.handled;
  }

  /* ---------- 数值：按住横向拖动微调、双击键入 ---------- */

  static const _scrubRange = 300.0;

  void _onValDown(PointerDownEvent e) {
    if (widget.disabled) return;
    _scrubDown = true;
    _scrubStartX = e.localPosition.dx;
    _scrubStartValue = widget.value;
    _scrubActive = false;
  }

  void _onValMove(PointerMoveEvent e) {
    if (widget.disabled || !_scrubDown) return;
    final dx = e.localPosition.dx - _scrubStartX;
    // 约 2px 的滞回：确认拖动意图后才起效，单击 / 双击键入不受影响
    if (!_scrubActive) {
      if (dx.abs() < 2) return;
      _scrubActive = true;
      setState(() => _scrubbing = true);
    }
    // 拖满 300px 走完整个范围，比轨道更缓，便于细调
    final next = _bent
        ? _fromTrack(_toTrack(_scrubStartValue) + dx / _scrubRange)
        : _scrubStartValue + (dx / _scrubRange) * (widget.max - widget.min);
    _emit(_quantize(next));
  }

  void _onValUp(PointerEvent e) {
    if (!_scrubDown) return;
    final tapped = !_scrubActive;
    _scrubDown = false;
    _scrubActive = false;
    if (_scrubbing) setState(() => _scrubbing = false);
    // 触屏点按数字：直接进入键入（桌面仍为双击键入）
    if (tapped && e.kind == PointerDeviceKind.touch) _startEdit();
  }

  void _startEdit() {
    if (widget.disabled) return;
    _editController.text = _plain(widget.value);
    setState(() => _editing = true);
  }

  void _commitEdit() {
    if (!_editing) return;
    setState(() => _editing = false);
    final raw = _editController.text.trim().replaceAll(
      RegExp(r'[^0-9.+\-eE]'),
      '',
    );
    final n = double.tryParse(raw);
    if (n == null || !n.isFinite) return;
    _emit(_quantize(n));
  }

  void _cancelEdit() {
    if (!_editing) return;
    setState(() => _editing = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final size = fsLabel * context.uiZoom;
    final showReset =
        widget.defaultValue != null &&
        !widget.disabled &&
        (widget.value - widget.defaultValue!).abs() > 1e-9;

    final head = Row(
      children: [
        if (widget.icon != null) ...[
          AppIcon(widget.icon!, size: 14, color: t.text3),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Tooltip(
            message: tr(context, widget.title),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onDoubleTap: widget.onReset,
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: size, color: t.text2, height: 1.2),
              ),
            ),
          ),
        ),
        if (showReset) ...[
          _ResetButton(
            onTap: () {
              final reset = widget.onReset;
              if (reset != null) {
                reset();
              } else {
                _emit(_quantize(widget.defaultValue!));
              }
            },
          ),
          const SizedBox(width: 6),
        ],
        _editing
            ? _buildEditor(context, t, size)
            : _buildValue(context, t, size),
      ],
    );

    return Opacity(
      opacity: widget.disabled ? 0.45 : 1,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: const EdgeInsets.only(bottom: 4), child: head),
          _buildTrack(context, t),
        ],
      ),
    );
  }

  Widget _buildValue(BuildContext context, ThemeTokens t, double size) =>
      Tooltip(
        message: tr(context, '按住拖动微调 · 双击键入'),
        child: MouseRegion(
          cursor: widget.disabled
              ? SystemMouseCursors.basic
              : SystemMouseCursors.resizeLeftRight,
          onEnter: (_) => setState(() => _valHovered = true),
          onExit: (_) => setState(() => _valHovered = false),
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onValDown,
            onPointerMove: _onValMove,
            onPointerUp: _onValUp,
            onPointerCancel: _onValUp,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onDoubleTap: _startEdit,
              child: AnimatedContainer(
                duration: durHover,
                curve: easeSoft,
                padding: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  color: _scrubbing
                      ? t.active
                      : _valHovered
                      ? t.hover
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  widget.format?.call(widget.value) ?? _plain(widget.value),
                  style: TextStyle(
                    fontSize: size,
                    color: t.text,
                    height: 1.2,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _buildEditor(BuildContext context, ThemeTokens t, double size) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(5),
      borderSide: BorderSide(color: t.accent),
    );
    return SizedBox(
      width: 76,
      height: 20,
      child: Focus(
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            _cancelEdit();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: TextField(
          controller: _editController,
          autofocus: true,
          textAlign: TextAlign.right,
          style: TextStyle(
            fontSize: size,
            color: t.text,
            height: 1.2,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: t.bg,
            contentPadding: const EdgeInsets.symmetric(horizontal: 5),
            border: border,
            enabledBorder: border,
            focusedBorder: border,
          ),
          onSubmitted: (_) => _commitEdit(),
          onTapOutside: (_) => _commitEdit(),
        ),
      ),
    );
  }

  Widget _buildTrack(BuildContext context, ThemeTokens t) => MouseRegion(
    cursor: widget.disabled
        ? SystemMouseCursors.basic
        : SystemMouseCursors.click,
    onEnter: (_) => setState(() => _trackHovered = true),
    onExit: (_) => setState(() => _trackHovered = false),
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _onTrackDown,
      onPointerMove: _onTrackMove,
      onPointerUp: _onTrackUp,
      onPointerCancel: _onTrackUp,
      child: Focus(
        focusNode: _trackFocus,
        canRequestFocus: !widget.disabled,
        onFocusChange: (v) => setState(() => _focused = v),
        onKeyEvent: _onTrackKey,
        child: SizedBox(
          height: _trackHeight,
          child: LayoutBuilder(
            builder: (context, constraints) {
              _trackWidth = constraints.maxWidth;
              final travel = math.max(1.0, _trackWidth - _thumbSize);
              final frac = _toTrack(widget.value);
              final center = widget.min < 0 && widget.max > 0
                  ? _toTrack(0)
                  : 0.0;
              final lo = _thumbSize / 2 + math.min(frac, center) * travel;
              final hi = _thumbSize / 2 + math.max(frac, center) * travel;
              final thumbX = _thumbSize / 2 + frac * travel;

              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: (_trackHeight - _grooveHeight) / 2,
                    height: _grooveHeight,
                    child: CustomPaint(
                      painter: _TrackPainter(
                        groove: t.lineStrong,
                        fill: t.accent,
                        lo: lo,
                        hi: hi,
                      ),
                    ),
                  ),
                  Positioned(
                    left: thumbX - _thumbSize / 2,
                    top: (_trackHeight - _thumbSize) / 2,
                    child: AnimatedScale(
                      scale: _dragging ? 1.22 : (_trackHovered ? 1.08 : 1),
                      duration: durHover,
                      curve: easeSoft,
                      child: AnimatedContainer(
                        duration: durHover,
                        curve: easeSoft,
                        width: _thumbSize,
                        height: _thumbSize,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF4F2EE),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: const Color(0x40000000),
                            width: 0.5,
                          ),
                          boxShadow: [
                            const BoxShadow(
                              offset: Offset(0, 1),
                              blurRadius: 3,
                              color: Color(0x73000000),
                            ),
                            if (_dragging)
                              BoxShadow(
                                color: t.accent.withValues(alpha: 0.25),
                                spreadRadius: 6,
                              )
                            else if (_focused)
                              BoxShadow(
                                color: t.accent.withValues(alpha: 0.4),
                                spreadRadius: 3,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
}

class _ResetButton extends StatelessWidget {
  const _ResetButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Pressable(
      onTap: onTap,
      tooltip: tr(context, '复位此值'),
      pressedScale: 1,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: durHover,
        curve: easeSoft,
        width: 18,
        height: 18,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: hovered ? t.active : Colors.transparent,
          borderRadius: BorderRadius.circular(5),
        ),
        child: AppIcon(
          LucideIcons.rotateCcw,
          size: 11,
          color: hovered ? t.text : t.text3,
        ),
      ),
    );
  }
}

class _TrackPainter extends CustomPainter {
  const _TrackPainter({
    required this.groove,
    required this.fill,
    required this.lo,
    required this.hi,
  });

  final Color groove;
  final Color fill;
  final double lo;
  final double hi;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(3));
    canvas.drawRRect(rrect, Paint()..color = groove);
    canvas.save();
    canvas.clipRRect(rrect);
    // 凹槽内阴影：inset 0 1px 1.5px rgba(0,0,0,.18)
    final shade = Rect.fromLTWH(0, 0, size.width, 1.5);
    canvas.drawRect(
      shade,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x2E000000), Color(0x00000000)],
        ).createShader(shade),
    );
    if (hi > lo) {
      canvas.drawRect(
        Rect.fromLTRB(lo, 0, hi, size.height),
        Paint()..color = fill,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TrackPainter old) =>
      old.groove != groove || old.fill != fill || old.lo != lo || old.hi != hi;
}

/// 与 JS 的 String(number) 一致：整数不带小数点，其余去掉尾随零
String _plain(double v) {
  final r = double.parse(v.toStringAsFixed(4));
  if (r == r.roundToDouble()) return r.toInt().toString();
  return r.toString();
}
