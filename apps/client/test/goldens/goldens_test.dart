@Tags(['golden'])
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wcalendar/core/theme/app_theme.dart';
import 'package:wcalendar/core/theme/tokens.dart';
import 'package:wcalendar/core/widgets/components.dart';
import 'package:wcalendar/features/calendar/presentation/mini_month_calendar.dart';
import 'package:wcalendar/l10n/generated/app_localizations.dart';

import '../support.dart';

/// Screenshot tests for the design system and the shell. Update after an
/// intended visual change with:
///   flutter test --update-goldens test/goldens
void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  for (final dark in [false, true]) {
    final mode = dark ? 'dark' : 'light';

    testWidgets('components ($mode)', (tester) async {
      tester.view.physicalSize = const Size(900, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: dark ? AppTheme.dark() : AppTheme.light(),
            locale: const Locale('ru'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            home: const Scaffold(body: _Gallery()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(_Gallery),
        matchesGoldenFile('images/components_$mode.png'),
      );
    });

    for (final (name, size) in [
      ('desktop', desktopSize),
      ('phone', phoneSize),
    ]) {
      testWidgets('shell $name ($mode)', (tester) async {
        await pumpApp(
          tester,
          size: size,
          preferences: {
            'appearance.themeMode': dark ? 'dark' : 'light',
            'updates.autoCheck': false,
          },
        );

        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('images/shell_${name}_$mode.png'),
        );
      });
    }
  }
}

class _Gallery extends StatelessWidget {
  const _Gallery();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget row(List<Widget> children) => Wrap(
      spacing: WTokens.space3,
      runSpacing: WTokens.space3,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: children,
    );
    return Padding(
      padding: const EdgeInsets.all(WTokens.space6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: WTokens.space4,
              children: [
                Text('Заголовок H1', style: theme.textTheme.headlineSmall),
                Text('Заголовок H2', style: theme.textTheme.titleLarge),
                Text(
                  'Основной текст 14/20. Время 09:30–10:45',
                  style: theme.textTheme.bodyMedium,
                ),
                Text('08:00  12:00  18:00', style: AppTheme.timeLabel(context)),
                row([
                  FilledButton(
                    onPressed: () {},
                    child: const Text('Сохранить'),
                  ),
                  OutlinedButton(onPressed: () {}, child: const Text('Отмена')),
                  TextButton(onPressed: () {}, child: const Text('Подробнее')),
                  const FilledButton(
                    onPressed: null,
                    child: Text('Недоступно'),
                  ),
                ]),
                const TextField(
                  decoration: InputDecoration(
                    labelText: 'Название',
                    hintText: 'Например, «Встреча с командой»',
                  ),
                ),
                row([
                  for (final c in WCategory.values)
                    CategoryChip(name: c.name, color: c.color),
                ]),
                row([
                  for (final s in SyncStatus.values) SyncStatusBadge(status: s),
                ]),
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 0, label: Text('День')),
                    ButtonSegment(value: 1, label: Text('Неделя')),
                    ButtonSegment(value: 2, label: Text('Месяц')),
                  ],
                  selected: const {0},
                  onSelectionChanged: (_) {},
                ),
              ],
            ),
          ),
          const SizedBox(width: WTokens.space6),
          SizedBox(
            width: 260,
            child: Column(
              children: [
                MiniMonthCalendar(
                  selected: DateTime.utc(2026, 12, 15),
                  today: DateTime.utc(2026, 12, 3),
                  onSelected: (_) {},
                ),
                const SizedBox(
                  height: 240,
                  child: EmptyState(
                    icon: Icons.check_circle_outline,
                    title: 'Задач пока нет',
                    message: 'Пустое состояние с пояснением.',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
