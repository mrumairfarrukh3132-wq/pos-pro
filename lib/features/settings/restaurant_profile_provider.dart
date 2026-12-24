import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_provider.dart';
import 'restaurant_profile_repository.dart';

final restaurantProfileProvider = FutureProvider<RestaurantProfile>((ref) async {
  final database = await ref.watch(posDatabaseProvider.future);
  return RestaurantProfileRepository(database).loadOrCreate();
});
