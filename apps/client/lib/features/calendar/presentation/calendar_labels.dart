import '../../../core/theme/tokens.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../domain/calendar_navigation.dart';

extension CalendarViewLabel on CalendarView {
  String label(AppLocalizations l10n) => switch (this) {
    CalendarView.day => l10n.viewDay,
    CalendarView.week => l10n.viewWeek,
    CalendarView.month => l10n.viewMonth,
    CalendarView.year => l10n.viewYear,
  };
}

extension CategoryLabel on WCategory {
  String label(AppLocalizations l10n) => switch (this) {
    WCategory.work => l10n.categoryWork,
    WCategory.personal => l10n.categoryPersonal,
    WCategory.family => l10n.categoryFamily,
    WCategory.health => l10n.categoryHealth,
    WCategory.sport => l10n.categorySport,
    WCategory.leisure => l10n.categoryLeisure,
    WCategory.meeting => l10n.categoryMeeting,
    WCategory.important => l10n.categoryImportant,
  };
}
