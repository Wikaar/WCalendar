import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/theme/category_colors.dart';
import '../../core/theme/tokens.dart';
import 'database.dart';

/// Initial content of a new database: the default "Personal" calendar and the
/// eight seeded categories (docs/PRODUCT_SPEC.md §5.2). Names come from the
/// UI language at first start.
final class SeedData {
  const SeedData({
    required this.calendarName,
    required this.categoryNames,
    required this.now,
  });

  final String calendarName;

  /// Display name for each seeded category.
  final Map<WCategory, String> categoryNames;
  final DateTime now;

  Future<void> apply(AppDatabase db) async {
    const uuid = Uuid();
    final now = this.now.toUtc();
    await db.batch((b) {
      b.insert(
        db.calendars,
        CalendarsCompanion.insert(
          id: uuid.v4(),
          name: calendarName,
          colorHex: CategoryColors.toHex(WCategory.personal.color),
          isDefault: const Value(true),
          createdAt: now,
          updatedAt: now,
        ),
      );
      for (final category in WCategory.values) {
        b.insert(
          db.categories,
          CategoriesCompanion.insert(
            id: uuid.v4(),
            name: categoryNames[category] ?? category.name,
            colorHex: CategoryColors.toHex(category.color),
            sortOrder: Value(category.index),
            isDefault: const Value(true),
            createdAt: now,
            updatedAt: now,
          ),
        );
      }
    });
  }
}
