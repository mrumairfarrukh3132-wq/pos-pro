import 'package:flutter_test/flutter_test.dart';
import 'package:pos_pro/features/tables/tables_repository.dart';

void main() {
  test('floor plan geometry rejects overlapping table rectangles with gap', () {
    expect(TableLayoutGeometry.overlaps(
      x: 0, y: 0, width: 100, height: 70,
      otherX: 105, otherY: 0, otherWidth: 100, otherHeight: 70,
    ), isTrue);
  });

  test('floor plan geometry allows separated table rectangles', () {
    expect(TableLayoutGeometry.overlaps(
      x: 0, y: 0, width: 100, height: 70,
      otherX: 120, otherY: 0, otherWidth: 100, otherHeight: 70,
    ), isFalse);
  });

  test('floor plan geometry detects vertical intersection', () {
    expect(TableLayoutGeometry.overlaps(
      x: 0, y: 0, width: 100, height: 70,
      otherX: 20, otherY: 60, otherWidth: 100, otherHeight: 70,
    ), isTrue);
  });
}
