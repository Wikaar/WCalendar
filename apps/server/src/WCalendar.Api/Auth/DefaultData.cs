using WCalendar.Infrastructure.Persistence;

namespace WCalendar.Api.Auth;

/// <summary>
/// What a new account starts with, matching the offline client's seed: a default calendar
/// and the eight categories of design/tokens.json.
/// </summary>
public static class DefaultData
{
    private static readonly (string Key, string Name, string Color)[] RuCategories =
    [
        ("work", "Работа", "#2878F0"),
        ("personal", "Личное", "#20A66A"),
        ("family", "Семья", "#B14FD8"),
        ("health", "Здоровье", "#E65A91"),
        ("sport", "Спорт", "#8FA61C"),
        ("leisure", "Досуг", "#10AFC0"),
        ("meeting", "Встречи", "#E58A19"),
        ("important", "Важное", "#E4475D"),
    ];

    public const string DefaultCalendarName = "Личный";
    public const string DefaultCalendarColor = "#20A66A";

    public static void AddFor(WCalendarDbContext db, User user, DateTime now)
    {
        ArgumentNullException.ThrowIfNull(db);
        ArgumentNullException.ThrowIfNull(user);
        var calendar = new Calendar
        {
            Id = Guid.CreateVersion7(),
            OwnerUserId = user.Id,
            Name = DefaultCalendarName,
            ColorHex = DefaultCalendarColor,
            IsDefault = true,
            CreatedAt = now,
            UpdatedAt = now,
            Version = 1,
        };
        db.Calendars.Add(calendar);
        db.CalendarMembers.Add(new CalendarMember
        {
            Id = Guid.CreateVersion7(),
            CalendarId = calendar.Id,
            UserId = user.Id,
            Role = Roles.Owner,
            JoinedAt = now,
            CreatedAt = now,
            UpdatedAt = now,
            Version = 1,
        });
        for (var i = 0; i < RuCategories.Length; i++)
        {
            var (key, name, color) = RuCategories[i];
            db.Categories.Add(new Category
            {
                Id = Guid.CreateVersion7(),
                UserId = user.Id,
                Name = name,
                ColorHex = color,
                IconKey = key,
                SortOrder = i,
                IsDefault = true,
                CreatedAt = now,
                UpdatedAt = now,
                Version = 1,
            });
        }
    }
}
