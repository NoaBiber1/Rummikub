import 'package:flutter/material.dart';

import 'tabletop.dart';

/// The main button of the tabletop screens: wood brown like the correction
/// screen's Solve, with the states a hover-driven screen needs.
///
/// A lighter wood and a lift on hover, a darker wood when pressed, and the
/// Solve button's washed-out tan when disabled. Material animates every change
/// below over 200 ms.
ButtonStyle brandButtonStyle({bool compact = false}) {
  return ButtonStyle(
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) {
        return TableColors.woodDisabled;
      }
      if (states.contains(WidgetState.pressed)) return TableColors.woodPressed;
      if (states.contains(WidgetState.hovered) ||
          states.contains(WidgetState.focused)) {
        return TableColors.woodHover;
      }
      return TableColors.wood;
    }),
    foregroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.disabled)
          ? const Color(0xE6FFFFFF)
          : Colors.white,
    ),
    elevation: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return 0;
      return states.contains(WidgetState.hovered) ? 6 : 1;
    }),
    shadowColor: const WidgetStatePropertyAll(Color(0x803B2A14)),
    minimumSize: WidgetStatePropertyAll(Size(0, compact ? 40 : 56)),
    padding: WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: compact ? 14 : 28),
    ),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    textStyle: WidgetStatePropertyAll(
      TextStyle(fontWeight: FontWeight.w700, fontSize: compact ? 14 : 17),
    ),
    animationDuration: const Duration(milliseconds: 200),
  );
}

/// The quiet partner of [brandButtonStyle]: cream with wood lettering and a
/// tan outline.
ButtonStyle brandLightButtonStyle({bool compact = false}) {
  return brandButtonStyle(compact: compact).copyWith(
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return const Color(0x99FFFCF5);
      if (states.contains(WidgetState.pressed)) return TableColors.tan;
      if (states.contains(WidgetState.hovered) ||
          states.contains(WidgetState.focused)) {
        return Colors.white;
      }
      return TableColors.cream;
    }),
    foregroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.disabled)
          ? const Color(0x994A3520)
          : TableColors.wood,
    ),
    side: const WidgetStatePropertyAll(
      BorderSide(color: TableColors.fieldBorder),
    ),
  );
}
