import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rummikub_assistant/widgets/table_scene.dart';
import 'package:rummikub_assistant/widgets/tabletop.dart';

void main() {
  const sizes = {
    'desktop': Size(1100, 900),
    'tablet': Size(768, 1024),
    'phone': Size(390, 844),
    'small phone': Size(320, 640),
  };

  group('SceneLayout', () {
    for (final entry in sizes.entries) {
      group(entry.key, () {
        final layout = SceneLayout.of(entry.value);
        final scene = Offset.zero & layout.size;

        test(
            'stacks header, horizon, photo spot, player rack, button top to '
            'bottom without overlap', () {
          expect(layout.header.bottom, lessThanOrEqualTo(layout.horizon));
          expect(layout.horizon, lessThan(layout.board.top));
          expect(layout.board.bottom, lessThan(layout.playerRack.top));
          expect(layout.playerRack.bottom, lessThan(layout.recognize.top));
          expect(
              layout.recognize.bottom, lessThanOrEqualTo(layout.startOver.top));
        });

        test('keeps the photo spot clear of the stacks on the horizon', () {
          expect(
            layout.board.top,
            greaterThanOrEqualTo(
              layout.horizon + TabletopPainter.stackDepth(layout.size.width),
            ),
          );
        });

        test('keeps everything inside the scene', () {
          for (final rect in [
            layout.header,
            layout.board,
            layout.playerRack,
            layout.recognize,
            layout.startOver,
          ]) {
            expect(scene.contains(rect.topLeft), isTrue, reason: '$rect');
            expect(
              rect.right,
              lessThanOrEqualTo(scene.right + 0.5),
              reason: '$rect',
            );
            expect(
              rect.bottom,
              lessThanOrEqualTo(scene.bottom + 0.5),
              reason: '$rect',
            );
          }
        });

        test('is symmetric left to right', () {
          expect(layout.board.center.dx, closeTo(scene.center.dx, 0.01));
          expect(layout.playerRack.center.dx, closeTo(scene.center.dx, 0.01));
          expect(layout.recognize.center.dx, closeTo(scene.center.dx, 0.01));
        });

        test('shows depth: the photo spot is wider at the near edge', () {
          expect(layout.boardInset, greaterThan(0));
          expect(layout.boardInset * 2, lessThan(layout.board.width / 2));
        });
      });
    }

    test('a short window gets the minimum height, to be scrolled', () {
      final layout = SceneLayout.of(const Size(1100, 400));

      expect(layout.size.height, SceneLayout.minHeight);
      expect(layout.board.height, greaterThan(150));
    });

    test('only narrow screens are compact', () {
      expect(SceneLayout.of(const Size(390, 844)).compact, isTrue);
      expect(SceneLayout.of(const Size(900, 800)).compact, isFalse);
    });
  });

  group('photo spot shape', () {
    test('the outline contains the middle and not the far corners', () {
      const size = Size(400, 200);
      final path = TableSpotPainter.outline(size, 60);

      expect(path.contains(const Offset(200, 100)), isTrue);
      expect(path.contains(const Offset(390, 195)), isTrue);
      expect(path.contains(const Offset(3, 3)), isFalse);
      expect(path.contains(const Offset(397, 3)), isFalse);
    });
  });
}
