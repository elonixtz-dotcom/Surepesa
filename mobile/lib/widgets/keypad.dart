import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/format.dart';
import '../core/theme.dart';

/// SurePesa's own number pad, used instead of the phone keyboard for PINs and amounts.
///
/// Digits never pass through a third-party keyboard app (which could log them), the keys are
/// large and always in the same place, and each press answers with a small pop and a haptic.
/// A physical keyboard still works: digits, Backspace and Enter.
class SpKeypad extends StatelessWidget {
  const SpKeypad({
    super.key,
    required this.onDigit,
    required this.onBackspace,
    this.onClear,
    this.extraKey,
    this.onExtra,
    this.enabled = true,
    this.dark = false,
  });

  /// Light keys on the night background (unlock screen).
  final bool dark;

  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;

  /// Long-press on backspace.
  final VoidCallback? onClear;

  /// The bottom-left key: "000" for amounts, or nothing for a PIN.
  final String? extraKey;
  final VoidCallback? onExtra;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    Widget row(List<Widget> keys) => Row(children: [for (final k in keys) Expanded(child: k)]);
    Widget digit(String d) => _Key(label: d, dark: dark, enabled: enabled, onTap: () => onDigit(d));
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        row([digit('1'), digit('2'), digit('3')]),
        row([digit('4'), digit('5'), digit('6')]),
        row([digit('7'), digit('8'), digit('9')]),
        row([
          extraKey == null
              ? const SizedBox(height: _Key.height)
              : _Key(label: extraKey!, small: true, dark: dark, enabled: enabled, onTap: onExtra ?? () {}),
          digit('0'),
          _Key(
            icon: Icons.backspace_outlined,
            semantics: 'Delete',
            dark: dark,
            enabled: enabled,
            onTap: onBackspace,
            onLongPress: onClear,
          ),
        ]),
      ],
    );
  }
}

class _Key extends StatefulWidget {
  const _Key(
      {this.label,
      this.icon,
      this.semantics,
      this.small = false,
      this.dark = false,
      required this.enabled,
      required this.onTap,
      this.onLongPress});

  static const height = 72.0;

  final String? label;
  final IconData? icon;
  final String? semantics;
  final bool small;
  final bool dark;
  final bool enabled;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<_Key> createState() => _KeyState();
}

class _KeyState extends State<_Key> with SingleTickerProviderStateMixin {
  late final AnimationController _press = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  void _tap() {
    if (!widget.enabled) return;
    HapticFeedback.selectionClick();
    if (!(MediaQuery.maybeDisableAnimationsOf(context) ?? false)) _press.forward(from: 0);
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final base = widget.dark ? Colors.white : SpColors.ink;
    final color = widget.enabled ? base : base.withValues(alpha: 0.4);
    return Semantics(
      button: true,
      label: widget.semantics ?? widget.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _tap,
        onLongPress: widget.enabled && widget.onLongPress != null
            ? () {
                HapticFeedback.mediumImpact();
                widget.onLongPress!();
              }
            : null,
        child: SizedBox(
          height: _Key.height,
          child: AnimatedBuilder(
            animation: _press,
            builder: (context, child) {
              final t = _press.value;
              final bump = math.sin(math.pi * t);
              final round = widget.label != null && !widget.small;
              return Stack(
                alignment: Alignment.center,
                children: [
                  // A ring blooms out from the key and fades.
                  if (t > 0 && t < 1)
                    Container(
                      width: 58 + 14 * t,
                      height: 58 + 14 * t,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: SpColors.teal.withValues(alpha: 0.4 * (1 - t)), width: 1.5),
                      ),
                    ),
                  Transform.scale(
                    scale: 1 - 0.1 * bump,
                    child: round
                        ? Container(
                            width: 58,
                            height: 58,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Color.lerp(widget.dark ? SpColors.glass : SpColors.ground,
                                  widget.dark ? const Color(0x55F57C12) : SpColors.mint, bump),
                              border: Border.all(color: widget.dark ? SpColors.glassBorder : SpColors.line),
                              boxShadow:
                                  widget.dark ? null : const [BoxShadow(color: Color(0x141D140E), blurRadius: 8, offset: Offset(0, 3))],
                            ),
                            child: child,
                          )
                        : child,
                  ),
                ],
              );
            },
            child: widget.icon != null
                ? Icon(widget.icon, color: color, size: 24)
                : Text(
                    widget.label!,
                    textAlign: TextAlign.center,
                    style: widget.small
                        ? TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: widget.dark ? SpColors.tealLight : SpColors.teal)
                        : moneyStyle(size: 24, color: color).copyWith(fontWeight: FontWeight.w600),
                  ),
          ),
        ),
      ),
    );
  }
}

/// The PIN as dots: one per digit typed, popping in as each arrives, with empty rings up to
/// the shortest PIN. Shakes when [shake] changes (a wrong PIN).
class PinDots extends StatefulWidget {
  const PinDots(
      {super.key, required this.length, this.minLength = 4, this.maxLength = 6, this.shake = 0, this.error = false, this.dark = false});

  final bool dark;

  final int length;
  final int minLength;
  final int maxLength;

  /// Bump this to shake the dots once.
  final int shake;
  final bool error;

  @override
  State<PinDots> createState() => _PinDotsState();
}

class _PinDotsState extends State<PinDots> with SingleTickerProviderStateMixin {
  late final AnimationController _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));

  @override
  void didUpdateWidget(PinDots old) {
    super.didUpdateWidget(old);
    if (old.shake != widget.shake && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      HapticFeedback.heavyImpact();
      _shake.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _shake.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final slots = math.max(widget.minLength, math.min(widget.length + 1, widget.maxLength));
    final fill =
        widget.error ? (widget.dark ? const Color(0xFFFF8A80) : SpColors.negative) : (widget.dark ? SpColors.tealLight : SpColors.teal);
    final empty = widget.dark ? const Color(0x55FFE6D6) : SpColors.border;
    return Semantics(
      label: '${widget.length} digits entered',
      child: AnimatedBuilder(
        animation: _shake,
        builder: (context, child) => Transform.translate(
          offset: Offset(math.sin(_shake.value * math.pi * 6) * 10 * (1 - _shake.value), 0),
          child: child,
        ),
        child: SizedBox(
          height: 24,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < slots; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  child: TweenAnimationBuilder<double>(
                    key: ValueKey('$i-${i < widget.length}'),
                    tween: Tween(begin: 0, end: 1),
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutBack,
                    builder: (context, v, _) {
                      final filled = i < widget.length;
                      return Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: filled ? fill : Colors.transparent,
                          border: Border.all(color: filled ? fill : empty, width: 2),
                          boxShadow: filled ? [BoxShadow(color: fill.withValues(alpha: 0.35 * v), blurRadius: 10)] : null,
                        ),
                        transform: Matrix4.diagonal3Values(filled ? 0.4 + 0.6 * v : 1, filled ? 0.4 + 0.6 * v : 1, 1),
                        transformAlignment: Alignment.center,
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Listens for a physical keyboard: digits, Backspace and Enter.
class KeypadKeys extends StatelessWidget {
  const KeypadKeys({super.key, required this.onDigit, required this.onBackspace, this.onEnter, required this.child});

  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;
  final VoidCallback? onEnter;
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
          final digit = _digitKeys[event.logicalKey];
          if (digit != null) {
            onDigit(digit);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.backspace) {
            onBackspace();
            return KeyEventResult.handled;
          }
          if (onEnter != null && (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
            onEnter!();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: child,
      );
}

// The top-row and numpad digit keys. Matched by key rather than by event.character, which
// is not always filled in on the web.
final _digitKeys = <LogicalKeyboardKey, String>{
  for (var i = 0; i < 10; i++) ...{
    [
      LogicalKeyboardKey.digit0, LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3, //
      LogicalKeyboardKey.digit4, LogicalKeyboardKey.digit5, LogicalKeyboardKey.digit6, LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8, LogicalKeyboardKey.digit9,
    ][i]: '$i',
    [
      LogicalKeyboardKey.numpad0, LogicalKeyboardKey.numpad1, LogicalKeyboardKey.numpad2, LogicalKeyboardKey.numpad3, //
      LogicalKeyboardKey.numpad4, LogicalKeyboardKey.numpad5, LogicalKeyboardKey.numpad6, LogicalKeyboardKey.numpad7,
      LogicalKeyboardKey.numpad8, LogicalKeyboardKey.numpad9,
    ][i]: '$i',
  },
};

/// Opens the amount pad as a sheet and returns the amount typed (digits only), or null if
/// dismissed. Shows the amount large, with thousands separators, as it is typed.
Future<String?> showAmountKeypad(BuildContext context, {String initial = '', String title = 'Amount', List<String> quick = const []}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(SpRadii.hero))),
    builder: (_) => _AmountPad(initial: initial.split('.').first, title: title, quick: quick),
  );
}

class _AmountPad extends StatefulWidget {
  const _AmountPad({required this.initial, required this.title, required this.quick});

  final String initial;
  final String title;
  final List<String> quick;

  @override
  State<_AmountPad> createState() => _AmountPadState();
}

class _AmountPadState extends State<_AmountPad> {
  late String _value = widget.initial == '0' ? '' : widget.initial;
  int _shake = 0;

  static const _maxDigits = 12;

  void _add(String digits) {
    final next = (_value + digits).replaceFirst(RegExp(r'^0+'), '');
    if (next.length > _maxDigits) {
      setState(() => _shake++);
      return;
    }
    setState(() => _value = next);
  }

  void _back() {
    if (_value.isEmpty) return;
    setState(() => _value = _value.substring(0, _value.length - 1));
  }

  void _done() => Navigator.of(context).pop(_value);

  @override
  Widget build(BuildContext context) {
    final shown = _value.isEmpty ? '0' : splitAmount(_value).whole;
    return KeypadKeys(
      onDigit: _add,
      onBackspace: _back,
      onEnter: _value.isEmpty ? null : _done,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(color: SpColors.border, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 14),
              Text(widget.title, textAlign: TextAlign.center, style: const TextStyle(color: SpColors.ink2, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              TweenAnimationBuilder<double>(
                key: ValueKey(_shake),
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 380),
                builder: (context, t, child) => Transform.translate(
                  offset: Offset(_shake == 0 ? 0 : math.sin(t * math.pi * 6) * 8 * (1 - t), 0),
                  child: child,
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text('TZS ', style: moneyStyle(size: 18, color: SpColors.inkMuted)),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 160),
                        transitionBuilder: (child, a) => FadeTransition(
                          opacity: a,
                          child: SlideTransition(position: Tween(begin: const Offset(0, 0.25), end: Offset.zero).animate(a), child: child),
                        ),
                        child: Text(
                          shown,
                          key: ValueKey(shown),
                          style: moneyStyle(size: 44, color: _value.isEmpty ? SpColors.inkMuted : SpColors.ink),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (widget.quick.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  children: [
                    for (final q in widget.quick)
                      ActionChip(label: Text(splitAmount(q).whole), onPressed: () => setState(() => _value = q)),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              SpKeypad(
                onDigit: _add,
                onBackspace: _back,
                onClear: () => setState(() => _value = ''),
                extraKey: '000',
                onExtra: () => _add('000'),
              ),
              const SizedBox(height: 8),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                onPressed: _value.isEmpty ? null : _done,
                child: const Text('Done'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
