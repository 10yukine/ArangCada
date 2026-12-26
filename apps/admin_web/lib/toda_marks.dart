import 'package:flutter/material.dart';

/// How one TODA looks on the map: a color and a letter, so telling two apart
/// never rests on color alone.
class TodaMark {
  const TodaMark(this.name, this.letter, this.color);
  final String name;
  final String letter;
  final Color color;

  /// For MapLibre, which takes colors as text.
  String get hex =>
      '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  // Dark enough for a white letter, and apart from each other for the common
  // kinds of color blindness.
  static const _colors = [
    Color(0xFF0B62B5),
    Color(0xFFB3400A),
    Color(0xFF00735C),
    Color(0xFF8A3B8F),
    Color(0xFF7A5B00),
    Color(0xFFB0245B),
    Color(0xFF3F4FA8),
    Color(0xFF4A6B1F),
  ];

  /// Marks for [names], given in alphabetical order so that a TODA keeps its
  /// mark whoever happens to be online.
  static Map<String, TodaMark> forAll(Iterable<String> names) {
    final sorted = names.toSet().toList()..sort();
    return {
      for (final (index, name) in sorted.indexed)
        name: TodaMark(
          name,
          String.fromCharCode(65 + index % 26),
          _colors[index % _colors.length],
        ),
    };
  }
}

class TodaBadge extends StatelessWidget {
  const TodaBadge(this.mark, {super.key});
  final TodaMark mark;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CircleAvatar(
      radius: 11,
      backgroundColor: mark.color,
      child: Text(
        mark.letter,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}
