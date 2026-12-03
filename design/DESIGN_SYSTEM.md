# WCalendar — Design System

## Brand
- Product name: WCalendar.
- Mark: rounded calendar tile with a stylized W.
- Personality: clear, calm, capable, modern.
- Avoid overly bright neon borders and excessive glow; reserve glow for selected/focused elements.

## Color tokens

### Dark theme
- `bg`: `#0E1424`
- `surface`: `#151F33`
- `surfaceElevated`: `#1C2942`
- `surfaceMuted`: `#202D47`
- `textPrimary`: `#F4F7FF`
- `textSecondary`: `#AAB6CC`
- `textMuted`: `#71809B`
- `border`: `#2B3A58`
- `primary`: `#7047E8`
- `primaryHover`: `#805CF0`
- `focus`: `#4BA3FF`

### Light theme
- `bg`: `#F4F6FB`
- `surface`: `#FFFFFF`
- `surfaceElevated`: `#FFFFFF`
- `surfaceMuted`: `#EAF0FA`
- `textPrimary`: `#172033`
- `textSecondary`: `#526078`
- `textMuted`: `#738099`
- `border`: `#DCE3EF`
- `primary`: `#6540D8`
- `primaryHover`: `#5633C6`
- `focus`: `#176ED1`

### Event category colors
- Work: `#2878F0`
- Personal: `#20A66A`
- Family: `#B14FD8`
- Health: `#E65A91`
- Sport: `#8FA61C`
- Leisure: `#10AFC0`
- Meeting: `#E58A19`
- Important: `#E4475D`
- Custom: user-selected, contrast-checked.

Category color is applied as a left stripe and soft tint, not a full saturated background by default.

Palette rules (v1.1):
- Category colors must stay distinguishable from each other and from `primary` (CIE76 ΔE ≥ 20). v1.0 had Family `#8A55E8` and Sport `#7A4BE0` at ΔE ≈ 5 and both nearly identical to `primary`; they were replaced.
- Event text never uses the category color. Text is `textPrimary`/`textSecondary` on the tinted background and must meet WCAG AA (4.5:1).
- The stripe is a non-text indicator and must reach 3:1 against the surface. In the light theme Leisure, Meeting and Sport are below 3:1 on white; the client darkens the stripe (HSL lightness) until 3:1 is reached. Apply the same check to user-defined custom colors.
- Category identity is also shown by name/icon, never by color alone.

## Typography
- Font: Inter (fallback system sans-serif). Bundle the font files with the app; do not fetch fonts at runtime (offline-first, no third-party requests by default).
- Display: 28/34, semibold.
- H1: 24/30, semibold.
- H2: 20/26, semibold.
- Body: 14/20, regular.
- Caption: 12/16, regular.
- Time labels: 12/16, medium, tabular figures.

## Spacing
Use 4 px base scale: 4, 8, 12, 16, 20, 24, 32, 40, 48.
- Desktop sidebar: 248–264 px.
- Main content padding: 24 px.
- Mobile horizontal padding: 16 px.
- Event block radius: 8 px.
- Card radius: 12 px.
- Dialog radius: 16 px.
- Button height: 40 px desktop, 48 px touch.

## Calendar grid
- Default snap (drag/resize/create step): 15 minutes (`snapMinutes`).
- Major horizontal line: 60 minutes, with hour label (`majorGridMinutes`).
- Minor visible line: 30 minutes by default (`minorGridMinutes`); user can choose 15, 30 or 60 (60 = no minor line).
- Snap and visible grid are independent settings.
- Time gutter desktop: 64 px; mobile: 48 px.
- Default visible range: 06:00–23:00; scroll to 00:00–24:00.
- Event minimum visual height: 28 px desktop, 40 px mobile.
- Current time line: high contrast, with small time pill.

## Components
- `PrimaryButton`, `IconButton`, `TextField`, `Dropdown`, `DateTimePicker`.
- `CalendarSidebar`, `CalendarToolbar`, `MiniMonthCalendar`.
- `TimeRuler`, `DayTimeline`, `WeekTimeline`, `MonthGrid`, `YearOverview`.
- `EventBlock`, `AllDayEventChip`, `CurrentTimeIndicator`.
- `CategoryChip`, `CalendarVisibilityRow`, `SyncStatusBadge`.
- `EventEditorSheet` on mobile; `EventEditorDialog` on desktop.
- `EmptyState`, `LoadingSkeleton`, `OfflineBanner`, `ConflictResolutionDialog`.

## Interaction states
Every interactive component must define default, hover, pressed, focused, disabled, and loading states where applicable. Focus rings must be visible. Use tooltips for icon-only desktop actions.
