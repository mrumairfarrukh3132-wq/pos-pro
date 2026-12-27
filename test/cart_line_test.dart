import 'package:flutter_test/flutter_test.dart';
import 'package:pos_pro/features/billing/billing_repository.dart';
import 'package:pos_pro/features/menu/menu_repository.dart';

void main() {
  const item = MenuItem(
    id: 'item-1',
    name: 'Burger',
    categoryId: 'food',
    description: '',
    available: true,
    channelPrices: {'dine_in': 50000},
    variants: [
      MenuVariant(id: 'small', name: 'Small', priceMinor: 50000),
      MenuVariant(id: 'large', name: 'Large', priceMinor: 75000),
    ],
    addons: [
      MenuAddon(name: 'Cheese', priceDeltaMinor: 10000),
      MenuAddon(name: 'Sauce', priceDeltaMinor: 2500),
    ],
  );

  test('cart line totals selected variant and modifiers in paisa', () {
    final line = CartLine(
      item: item,
      unitPriceMinor: 75000,
      variant: item.variants[1],
      selectedAddons: [item.addons[0], item.addons[1]],
      quantity: 2,
    );
    expect(line.modifierTotalMinor, 12500);
    expect(line.effectiveUnitPriceMinor, 87500);
    expect(line.lineTotalMinor, 175000);
  });

  test('cart line without variants or add-ons uses base price', () {
    final line = CartLine(item: item, unitPriceMinor: 50000);
    expect(line.modifierTotalMinor, 0);
    expect(line.effectiveUnitPriceMinor, 50000);
    expect(line.lineTotalMinor, 50000);
  });
}
