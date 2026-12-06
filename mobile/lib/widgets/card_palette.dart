import 'package:flutter/material.dart';

/// The designs a card holder can pick for a virtual card. The names match the API's
/// `colour` values; anything unknown falls back to [espresso], the SurePesa house colour.
class CardPalette {
  const CardPalette({required this.id, required this.label, required this.base, required this.lights, required this.accent});

  final String id;
  final String label;

  /// The card's ground, top-left to bottom-right.
  final List<Color> base;

  /// Three slow-drifting lights that make the face feel alive.
  final List<Color> lights;

  /// Wordmark, number glow and the stage shadow.
  final Color accent;

  /// A flat swatch for pickers.
  LinearGradient get swatch => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [lights[0], base[1], base[2]],
      );

  static const espresso = CardPalette(
    id: 'ESPRESSO',
    label: 'Espresso',
    base: [Color(0xFF1D140E), Color(0xFF2A1409), Color(0xFF140A05)],
    lights: [Color(0xFFF57C12), Color(0xFFE03A1E), Color(0xFFFFB25E)],
    accent: Color(0xFFFFB25E),
  );

  static const all = <CardPalette>[
    espresso,
    CardPalette(
      id: 'OCEAN',
      label: 'Ocean blue',
      base: [Color(0xFF0A1A33), Color(0xFF0F2A55), Color(0xFF071226)],
      lights: [Color(0xFF2F7BFF), Color(0xFF1BC1E6), Color(0xFF8FB8FF)],
      accent: Color(0xFF9CC8FF),
    ),
    CardPalette(
      id: 'SUNSET',
      label: 'Sunset orange',
      base: [Color(0xFFC2500C), Color(0xFFE8731A), Color(0xFF9A3A06)],
      lights: [Color(0xFFFFB347), Color(0xFFFF5A36), Color(0xFFFFE0A3)],
      accent: Color(0xFFFFF1D6),
    ),
    CardPalette(
      id: 'FOREST',
      label: 'Forest green',
      base: [Color(0xFF07201A), Color(0xFF0C3328), Color(0xFF051511)],
      lights: [Color(0xFF2BBF8A), Color(0xFF7ED957), Color(0xFF1C8C7A)],
      accent: Color(0xFF9BE8C6),
    ),
    CardPalette(
      id: 'ROSE',
      label: 'Rose',
      base: [Color(0xFF2A0A1C), Color(0xFF3D0F2A), Color(0xFF1C0612)],
      lights: [Color(0xFFFF4F8B), Color(0xFFB44DFF), Color(0xFFFF9EC0)],
      accent: Color(0xFFFFB3CF),
    ),
    CardPalette(
      id: 'GRAPHITE',
      label: 'Graphite',
      base: [Color(0xFF16171A), Color(0xFF24262B), Color(0xFF0D0E10)],
      lights: [Color(0xFF8A93A6), Color(0xFF4B5563), Color(0xFFC9D1DE)],
      accent: Color(0xFFDDE3EC),
    ),
  ];

  static CardPalette of(String? id) => all.firstWhere((p) => p.id == id, orElse: () => espresso);
}

/// A row of colour swatches; the chosen one carries a ring and a tick.
class CardColourPicker extends StatelessWidget {
  const CardColourPicker({super.key, required this.selected, required this.onChanged});

  final String selected;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        for (final p in CardPalette.all)
          Semantics(
            button: true,
            selected: p.id == CardPalette.of(selected).id,
            label: p.label,
            child: Tooltip(
              message: p.label,
              child: InkResponse(
                onTap: onChanged == null ? null : () => onChanged!(p.id),
                radius: 26,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 44,
                  height: 44,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: p.id == CardPalette.of(selected).id ? p.lights[0] : Colors.transparent,
                      width: 2.5,
                    ),
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(shape: BoxShape.circle, gradient: p.swatch),
                    child: p.id == CardPalette.of(selected).id ? const Icon(Icons.check_rounded, color: Colors.white, size: 20) : null,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The gold EMV contact chip, drawn so it stays sharp at any size.
class CardChip extends StatelessWidget {
  const CardChip({super.key, this.width = 44});

  final double width;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox(width: width, height: width * 0.76, child: const CustomPaint(painter: _ChipPainter())),
      );
}

class _ChipPainter extends CustomPainter {
  const _ChipPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(size.height * 0.2));
    canvas.drawRRect(
      r,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFF6E3A1), Color(0xFFD4AF5A), Color(0xFFF1D98C), Color(0xFFB48A3C)],
          stops: [0, 0.4, 0.6, 1],
        ).createShader(Offset.zero & size),
    );
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.028
      ..color = const Color(0xFF8A6A2C).withValues(alpha: 0.75);
    final w = size.width, h = size.height;
    // The contact pads: a centre pad with three lanes either side.
    final pad = RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.34, h * 0.22, w * 0.32, h * 0.56), Radius.circular(h * 0.08));
    canvas.drawRRect(pad, line);
    for (final y in [h / 3, h * 2 / 3]) {
      canvas.drawLine(Offset(0, y), Offset(w * 0.34, y), line);
      canvas.drawLine(Offset(w * 0.66, y), Offset(w, y), line);
    }
    canvas.drawLine(Offset(w / 2, 0), Offset(w / 2, h * 0.22), line);
    canvas.drawLine(Offset(w / 2, h * 0.78), Offset(w / 2, h), line);
    canvas.drawRRect(r, line..color = const Color(0xFF8A6A2C).withValues(alpha: 0.5));
  }

  @override
  bool shouldRepaint(_ChipPainter old) => false;
}

/// The colour choice tucked into one settings row: the current swatch and name, and the
/// swatches only once the row is opened. A pick folds it away again.
class CardColourSetting extends StatefulWidget {
  const CardColourSetting({super.key, required this.selected, required this.onChanged});

  final String selected;
  final ValueChanged<String>? onChanged;

  @override
  State<CardColourSetting> createState() => _CardColourSettingState();
}

class _CardColourSettingState extends State<CardColourSetting> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final p = CardPalette.of(widget.selected);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: widget.onChanged == null ? null : () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: p.swatch,
                    border: Border.all(color: Colors.white, width: 2),
                    boxShadow: [BoxShadow(color: p.lights[0].withValues(alpha: 0.35), blurRadius: 10, offset: const Offset(0, 3))],
                  ),
                ),
                const SizedBox(width: 14),
                const Expanded(child: Text('Card colour', style: TextStyle(fontWeight: FontWeight.w700))),
                Text(p.label, style: const TextStyle(color: Color(0xFF6B5B52), fontWeight: FontWeight.w600)),
                const SizedBox(width: 4),
                AnimatedRotation(
                  turns: _open ? 0.25 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: const Icon(Icons.chevron_right_rounded),
                ),
              ]),
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _open
              ? Padding(
                  padding: const EdgeInsets.only(left: 4, top: 4, bottom: 10),
                  child: CardColourPicker(
                    selected: widget.selected,
                    onChanged: (c) {
                      widget.onChanged?.call(c);
                      setState(() => _open = false);
                    },
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}
