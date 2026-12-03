import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wcalendar/core/theme/tokens.dart';
import 'package:wcalendar/data/db/database.dart';
import 'package:wcalendar/data/db/seed.dart';

void main() {
  test(
    'new database is seeded with a default calendar and 8 categories',
    () async {
      final db = AppDatabase(
        NativeDatabase.memory(),
        seed: SeedData(
          calendarName: 'Личный',
          categoryNames: {for (final c in WCategory.values) c: c.name},
          now: DateTime.utc(2026, 12, 3),
        ),
      );
      addTearDown(db.close);
      final calendars = await db.select(db.calendars).get();
      final categories = await db.select(db.categories).get();
      expect(calendars.single.isDefault, isTrue);
      expect(categories, hasLength(8));
      expect(categories.first.colorHex, '#2878F0');
    },
  );
}
