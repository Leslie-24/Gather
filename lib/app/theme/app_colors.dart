import 'package:flutter/material.dart';

/// Gather "Botanical Precision" palette (see design/gather_botanical_precision/DESIGN.md).
abstract final class AppColors {
  static const forest = Color(0xFF244C3B);
  static const forestDeep = Color(0xFF0A3526);
  static const sage = Color(0xFFA8BBA7);
  static const ivory = Color(0xFFF8F8F4);
  static const white = Color(0xFFFFFFFF);
  static const charcoal = Color(0xFF252B28);
  static const muted = Color(0xFF8A928D);
  static const lightGreen = Color(0xFFE8F0E9);
  static const surfaceLow = Color(0xFFEFF5F0);
  static const onSurfaceVariant = Color(0xFF414844);

  // System states
  static const amber = Color(0xFFD97706);
  static const amberText = Color(0xFFB45309);
  static const amberBg = Color(0xFFFEF3C7);
  static const coral = Color(0xFFDC2626);
  static const coralBg = Color(0xFFFEE2E2);
  static const peach = Color(0xFFFFDCC3);
  static const peachDeep = Color(0xFF6B3700);

  static const hairline = Color(0x14252B28); // rgba(37,43,40,0.08)
  static const inputBorder = Color(0x1F252B28); // 0.12

  /// Left coordination rail colours, assigned per group.
  static const groupRails = <Color>[
    Color(0xFF244C3B),
    Color(0xFFA8BBA7),
    Color(0xFFF2A65A),
    Color(0xFF6B3700),
    Color(0xFF4F7CAC),
    Color(0xFF9C6ADE),
    Color(0xFFD4A017),
    Color(0xFF3A8D8C),
  ];

  static Color railFor(String groupId) {
    var h = 0;
    for (final c in groupId.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return groupRails[h % groupRails.length];
  }
}

abstract final class AppShadows {
  static const card = [BoxShadow(color: Color(0x0A244C3B), blurRadius: 8, offset: Offset(0, 2))];
  static const floating = [
    BoxShadow(color: Color(0x14252B28), blurRadius: 32, offset: Offset(0, 12)),
    BoxShadow(color: Color(0x08252B28), blurRadius: 6, offset: Offset(0, 2)),
  ];
}

abstract final class AppSpacing {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 16.0;
  static const lg = 20.0;
  static const xl = 28.0;
  static const margin = 20.0;
  static const navClearance = 96.0;
}

abstract final class AppRadius {
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 20.0;
  static const nav = 24.0;
}
