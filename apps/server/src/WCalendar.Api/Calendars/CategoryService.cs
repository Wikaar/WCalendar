using System.Security.Claims;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using WCalendar.Api.Common;
using WCalendar.Infrastructure.Persistence;

namespace WCalendar.Api.Calendars;

public sealed record CategoryDto(
    Guid Id,
    string Name,
    string ColorHex,
    string? IconKey,
    int SortOrder,
    bool IsDefault,
    long Version,
    DateTime CreatedAt,
    DateTime UpdatedAt)
{
    public static CategoryDto From(Category c) =>
        new(c.Id, c.Name, c.ColorHex, c.IconKey, c.SortOrder, c.IsDefault, c.Version, c.CreatedAt, c.UpdatedAt);
}

/// <summary>Categories are personal (docs/DATA_MODEL.md → Category).</summary>
public sealed class CategoryService(WCalendarDbContext db, TimeProvider time)
{
    private DateTime Now => time.GetUtcNow().UtcDateTime;

    public async Task<IReadOnlyList<CategoryDto>> ListAsync(Guid userId, CancellationToken ct) =>
        [.. (await db.Categories.AsNoTracking()
            .Where(c => c.UserId == userId && c.DeletedAt == null)
            .OrderBy(c => c.SortOrder).ThenBy(c => c.CreatedAt)
            .ToListAsync(ct).ConfigureAwait(false)).Select(CategoryDto.From)];

    public async Task<MutationResult> CreateAsync(Guid userId, Patch body, CancellationToken ct)
    {
        var now = Now;
        var sortOrder = body.GetInt("sortOrder")
            ?? (await db.Categories.Where(c => c.UserId == userId && c.DeletedAt == null)
                .MaxAsync(c => (int?)c.SortOrder, ct).ConfigureAwait(false) ?? -1) + 1;
        var category = new Category
        {
            Id = Guid.CreateVersion7(),
            UserId = userId,
            Name = body.RequiredText("name", 60),
            ColorHex = body.Color("colorHex") ?? throw ApiException.Invalid("colorHex", "Required."),
            IconKey = body.Text("iconKey", 40),
            SortOrder = sortOrder,
            CreatedAt = now,
            UpdatedAt = now,
            Version = 1,
        };
        db.Categories.Add(category);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Created(CategoryDto.From(category), category.Id);
    }

    public async Task<MutationResult> UpdateAsync(Guid userId, Guid id, long baseVersion, Patch body, CancellationToken ct)
    {
        var category = await FindAsync(userId, id, ct).ConfigureAwait(false);
        Versions.Check(category, baseVersion, () => CategoryDto.From(category));
        if (body.Has("name"))
        {
            category.Name = body.RequiredText("name", 60);
        }

        if (body.Has("colorHex"))
        {
            category.ColorHex = body.Color("colorHex") ?? throw ApiException.Invalid("colorHex", "Required.");
        }

        if (body.Has("iconKey"))
        {
            category.IconKey = body.Text("iconKey", 40);
        }

        if (body.Has("sortOrder"))
        {
            category.SortOrder = body.GetInt("sortOrder") ?? category.SortOrder;
        }

        var now = Now;
        Versions.Touch(category, now);

        // Keep the snapshot on the user's own events current for shared viewers.
        var events = await db.Events
            .Where(e => e.CategoryId == id && e.CreatedByUserId == userId && e.DeletedAt == null)
            .ToListAsync(ct).ConfigureAwait(false);
        foreach (var e in events.Where(e => e.CategoryName != category.Name || e.CategoryColorHex != category.ColorHex))
        {
            e.CategoryName = category.Name;
            e.CategoryColorHex = category.ColorHex;
            Versions.Touch(e, now);
        }

        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.Ok(CategoryDto.From(category), category.Id);
    }

    /// <summary>Events keep their snapshot name/color; their <c>categoryId</c> becomes null.</summary>
    public async Task<MutationResult> DeleteAsync(Guid userId, Guid id, long baseVersion, CancellationToken ct)
    {
        var category = await FindAsync(userId, id, ct).ConfigureAwait(false);
        Versions.Check(category, baseVersion, () => CategoryDto.From(category));
        var now = Now;
        Versions.Tombstone(category, now);
        foreach (var e in await db.Events.Where(e => e.CategoryId == id).ToListAsync(ct).ConfigureAwait(false))
        {
            e.CategoryId = null;
            Versions.Touch(e, now);
        }

        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return MutationResult.NoContent(category.Id);
    }

    /// <summary>All or nothing: one stale <c>baseVersion</c> rejects the whole reorder.</summary>
    public async Task<MutationResult> ReorderAsync(Guid userId, Patch body, CancellationToken ct)
    {
        var items = body.Array("items") ?? throw ApiException.Invalid("items", "Required.");
        var now = Now;
        var changed = new List<Category>();
        foreach (var item in items.EnumerateArray())
        {
            var p = new Patch(item);
            var id = p.GetGuid("id") ?? throw ApiException.Invalid("items.id", "Required.");
            var baseVersion = p.GetInt("baseVersion") ?? throw ApiException.Invalid("items.baseVersion", "Required.");
            var sortOrder = p.GetInt("sortOrder") ?? throw ApiException.Invalid("items.sortOrder", "Required.");
            var category = await FindAsync(userId, id, ct).ConfigureAwait(false);
            Versions.Check(category, baseVersion, () => CategoryDto.From(category));
            if (category.SortOrder != sortOrder)
            {
                category.SortOrder = sortOrder;
                Versions.Touch(category, now);
            }

            changed.Add(category);
        }

        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return new MutationResult(StatusCodes.Status200OK, await ListAsync(userId, ct).ConfigureAwait(false), null);
    }

    private async Task<Category> FindAsync(Guid userId, Guid id, CancellationToken ct) =>
        await db.Categories.FirstOrDefaultAsync(c => c.Id == id && c.UserId == userId && c.DeletedAt == null, ct).ConfigureAwait(false)
            ?? throw ApiException.NotFound();
}

public static class CategoryEndpoints
{
    public static void MapCategories(this RouteGroupBuilder api)
    {
        ArgumentNullException.ThrowIfNull(api);
        var group = api.MapGroup("/categories").WithTags("Categories");

        group.MapGet("", async (ClaimsPrincipal user, CategoryService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.ListAsync(user.UserId(), ct).ConfigureAwait(false)));

        group.MapPost("", (JsonElement body, HttpContext http, ClaimsPrincipal user, CategoryService svc, Idempotency idem) =>
            idem.RunAsync(http, user.UserId(), "category", "create",
                () => svc.CreateAsync(user.UserId(), new Patch(body), http.RequestAborted)));

        group.MapPost("/reorder", (JsonElement body, HttpContext http, ClaimsPrincipal user, CategoryService svc, Idempotency idem) =>
            idem.RunAsync(http, user.UserId(), "category", "reorder",
                () => svc.ReorderAsync(user.UserId(), new Patch(body), http.RequestAborted)));

        group.MapPatch("/{id:guid}", (Guid id, JsonElement body, HttpContext http, ClaimsPrincipal user, CategoryService svc, Idempotency idem) =>
        {
            var version = Versions.Required(http);
            return idem.RunAsync(http, user.UserId(), "category", "update",
                () => svc.UpdateAsync(user.UserId(), id, version, new Patch(body), http.RequestAborted));
        });

        group.MapDelete("/{id:guid}", (Guid id, HttpContext http, ClaimsPrincipal user, CategoryService svc, Idempotency idem) =>
        {
            var version = Versions.Required(http);
            return idem.RunAsync(http, user.UserId(), "category", "delete",
                () => svc.DeleteAsync(user.UserId(), id, version, http.RequestAborted));
        });
    }
}
