import 'package:flutter/material.dart';
import '../menu/menu_repository.dart';

/// Touch-first menu: individual product tiles plus category group tiles.
/// Group tiles open a compact selector so several related supplies can be
/// added without leaving the order screen.
class MenuCatalogGrid extends StatelessWidget {
  const MenuCatalogGrid({
    super.key,
    required this.categories,
    required this.items,
    required this.priceFor,
    required this.onItemTap,
    required this.formatPrice,
  });

  final List<MenuCategory> categories;
  final List<MenuItem> items;
  final int Function(MenuItem item) priceFor;
  final ValueChanged<MenuItem> onItemTap;
  final String Function(int minor) formatPrice;

  @override
  Widget build(BuildContext context) {
    final groups = categories.where((category) =>
      items.any((item) => item.categoryId == category.id)).toList();
    final width = MediaQuery.sizeOf(context).width;
    final columns = width < 500 ? 2 : width < 850 ? 3 : width < 1200 ? 4 : 5;
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: 9,
        mainAxisSpacing: 9,
        childAspectRatio: 1.12,
      ),
      itemCount: groups.length + items.length,
      itemBuilder: (context, index) {
        if (index < groups.length) {
          final group = groups[index];
          final count = items.where((item) => item.categoryId == group.id).length;
          return _GroupTile(
            name: group.name,
            count: count,
            onTap: () => _openGroup(context, group),
          );
        }
        final item = items[index - groups.length];
        return _ItemTile(
          item: item,
          price: priceFor(item),
          priceText: formatPrice(priceFor(item)),
          onTap: () => onItemTap(item),
        );
      },
    );
  }

  Future<void> _openGroup(BuildContext context, MenuCategory group) async {
    final groupItems = items.where((item) => item.categoryId == group.id).toList();
    final width = MediaQuery.sizeOf(context).width;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) {
        final columns = width < 500 ? 2 : width < 850 ? 3 : 4;
        return SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * .72,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
              child: Row(children: [
                Expanded(child: Text(group.name,
                  style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
                Text('${groupItems.length} items',
                  style: Theme.of(sheetContext).textTheme.labelMedium),
              ]),
            ),
            Expanded(child: GridView.builder(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: 9,
                mainAxisSpacing: 9,
                childAspectRatio: 1.12,
              ),
              itemCount: groupItems.length,
              itemBuilder: (context, index) {
                final item = groupItems[index];
                return _ItemTile(
                  item: item,
                  price: priceFor(item),
                  priceText: formatPrice(priceFor(item)),
                  onTap: () => onItemTap(item),
                );
              },
            )),
          ]),
        );
      },
    );
  }
}

class _GroupTile extends StatelessWidget {
  const _GroupTile({required this.name, required this.count, required this.onTap});
  final String name;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.secondaryContainer,
    borderRadius: BorderRadius.circular(15),
    child: InkWell(
      borderRadius: BorderRadius.circular(15),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.folder_special_rounded, size: 32,
            color: Theme.of(context).colorScheme.onSecondaryContainer),
          const SizedBox(height: 8),
          Text(name, maxLines: 2, textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('$count items', style: Theme.of(context).textTheme.labelSmall),
        ]),
      ),
    ),
  );
}

class _ItemTile extends StatelessWidget {
  const _ItemTile({required this.item, required this.price, required this.priceText, required this.onTap});
  final MenuItem item;
  final int price;
  final String priceText;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    borderRadius: BorderRadius.circular(15),
    child: InkWell(
      borderRadius: BorderRadius.circular(15),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: Theme.of(context).dividerColor.withValues(alpha: .65)),
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.restaurant_menu_rounded, size: 30,
            color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 7),
          Text(item.name, maxLines: 2, textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(priceText, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontWeight: FontWeight.w800,
              color: Theme.of(context).colorScheme.primary)),
          if (item.variants.isNotEmpty || item.addons.isNotEmpty)
            Text('Options', style: Theme.of(context).textTheme.labelSmall),
        ]),
      ),
    ),
  );
}
