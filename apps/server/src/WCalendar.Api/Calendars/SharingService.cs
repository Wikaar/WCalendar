using System.Net.Mail;
using System.Security.Claims;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using WCalendar.Api.Auth;
using WCalendar.Api.Common;
using WCalendar.Api.Security;
using WCalendar.Infrastructure.Email;
using WCalendar.Infrastructure.Persistence;

namespace WCalendar.Api.Calendars;

public sealed record CalendarMemberDto(Guid Id, Guid UserId, string Email, string DisplayName, string Role, DateTime JoinedAt);

public sealed record InvitationDto(
    Guid Id,
    Guid CalendarId,
    string CalendarName,
    string CalendarColorHex,
    string InvitedEmail,
    string Role,
    string InvitedByName,
    string InvitedByEmail,
    DateTime ExpiresAt,
    DateTime CreatedAt);

/// <summary>
/// Shared calendars (docs/API_CONTRACT.md → Sharing): the owner invites people by email; an
/// invitee with that verified email accepts or declines. Membership changes reach every member's
/// devices through the sync feed (docs/DATA_MODEL.md → SyncChange).
/// </summary>
public sealed partial class SharingService(
    WCalendarDbContext db,
    Access access,
    IEmailSender email,
    IOptions<AppOptions> app,
    TimeProvider time,
    ILogger<SharingService> log)
{
    public static readonly TimeSpan InvitationLifetime = TimeSpan.FromDays(14);
    public const int MaxMembers = 50;

    private DateTime Now => time.GetUtcNow().UtcDateTime;

    // ------------------------------------------------------------------ members

    public async Task<IReadOnlyList<CalendarMemberDto>> MembersAsync(Guid userId, Guid calendarId, CancellationToken ct)
    {
        await access.RequireAsync(userId, calendarId, Roles.Viewer, ct).ConfigureAwait(false);
        var rows = await db.CalendarMembers
            .Where(m => m.CalendarId == calendarId && m.DeletedAt == null)
            .Join(db.Users, m => m.UserId, u => u.Id, (m, u) => new { m, u.Email, u.DisplayName })
            .AsNoTracking()
            .ToListAsync(ct).ConfigureAwait(false);
        return
        [
            .. rows
                .OrderByDescending(x => Access.Rank(x.m.Role))
                .ThenBy(x => x.m.JoinedAt)
                .Select(x => new CalendarMemberDto(x.m.Id, x.m.UserId, x.Email, x.DisplayName, x.m.Role, x.m.JoinedAt)),
        ];
    }

    /// <summary>Owner only; the owner's own role cannot change.</summary>
    public async Task<CalendarMemberDto> ChangeRoleAsync(Guid userId, Guid calendarId, Guid memberUserId, JsonElement body, CancellationToken ct)
    {
        await access.RequireAsync(userId, calendarId, Roles.Owner, ct).ConfigureAwait(false);
        var role = GuestRole(new Patch(body));
        var member = await LiveMemberAsync(calendarId, memberUserId, ct).ConfigureAwait(false);
        if (member.Role == Roles.Owner)
        {
            throw new ApiException(StatusCodes.Status422UnprocessableEntity, "OWNER_ROLE",
                "The owner's role cannot be changed.");
        }

        if (member.Role != role)
        {
            member.Role = role;
            Versions.Touch(member, Now);
            await db.SaveChangesAsync(ct).ConfigureAwait(false);
        }

        var user = await db.Users.AsNoTracking().FirstAsync(u => u.Id == memberUserId, ct).ConfigureAwait(false);
        return new CalendarMemberDto(member.Id, member.UserId, user.Email, user.DisplayName, member.Role, member.JoinedAt);
    }

    /// <summary>The owner removes someone, or a member leaves. The owner cannot leave.</summary>
    public async Task RemoveAsync(Guid userId, Guid calendarId, Guid memberUserId, CancellationToken ct)
    {
        var (_, role) = await access.RequireAsync(userId, calendarId, Roles.Viewer, ct).ConfigureAwait(false);
        if (memberUserId != userId && role != Roles.Owner)
        {
            throw ApiException.Forbidden("Only the owner can do this.");
        }

        var member = await db.CalendarMembers
            .FirstOrDefaultAsync(m => m.CalendarId == calendarId && m.UserId == memberUserId, ct).ConfigureAwait(false);
        if (member == null || member.DeletedAt != null)
        {
            return; // Already removed: the same outcome.
        }

        if (member.Role == Roles.Owner)
        {
            throw new ApiException(StatusCodes.Status422UnprocessableEntity, "OWNER_CANNOT_LEAVE",
                "The owner cannot leave the calendar.");
        }

        Versions.Tombstone(member, Now);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
    }

    // ------------------------------------------------------------------ invitations (owner)

    public async Task<IReadOnlyList<InvitationDto>> PendingForCalendarAsync(Guid userId, Guid calendarId, CancellationToken ct)
    {
        await access.RequireAsync(userId, calendarId, Roles.Owner, ct).ConfigureAwait(false);
        var now = Now;
        return await Dtos(db.CalendarInvitations.Where(i => i.CalendarId == calendarId && i.AcceptedAt == null
                && i.DeclinedAt == null && i.RevokedAt == null && i.ExpiresAt > now))
            .ToListAsync(ct).ConfigureAwait(false);
    }

    /// <summary>
    /// Invites <c>email</c> as EDITOR or VIEWER. Inviting the same address again renews the
    /// pending invitation (new role and expiry) and sends the email again.
    /// </summary>
    public async Task<InvitationDto> InviteAsync(Guid userId, Guid calendarId, JsonElement json, CancellationToken ct)
    {
        var (calendar, _) = await access.RequireAsync(userId, calendarId, Roles.Owner, ct).ConfigureAwait(false);
        var inviter = await db.Users.AsNoTracking().FirstAsync(u => u.Id == userId, ct).ConfigureAwait(false);
        if (inviter.EmailVerifiedAt == null)
        {
            throw new ApiException(StatusCodes.Status403Forbidden, "EMAIL_NOT_VERIFIED",
                "Verify your email before inviting people.");
        }

        if (calendar.IsArchived)
        {
            throw new ApiException(StatusCodes.Status422UnprocessableEntity, "CALENDAR_ARCHIVED",
                "The calendar is archived. Restore it to make changes.");
        }

        var body = new Patch(json);
        var address = NormalizeEmail(body.Text("email", 320));
        var role = GuestRole(body);
        if (address == inviter.Email)
        {
            throw ApiException.Invalid("email", "You are already a member.");
        }

        var memberEmails = db.CalendarMembers
            .Where(m => m.CalendarId == calendarId && m.DeletedAt == null)
            .Join(db.Users, m => m.UserId, u => u.Id, (m, u) => u.Email);
        if (await memberEmails.AnyAsync(e => e == address, ct).ConfigureAwait(false))
        {
            throw new ApiException(StatusCodes.Status409Conflict, "ALREADY_MEMBER", "This person is already a member.");
        }

        var now = Now;
        var pending = await db.CalendarInvitations
            .Where(i => i.CalendarId == calendarId && i.InvitedEmail == address && i.AcceptedAt == null
                && i.DeclinedAt == null && i.RevokedAt == null && i.ExpiresAt > now)
            .ToListAsync(ct).ConfigureAwait(false);
        var open = await db.CalendarInvitations.CountAsync(i => i.CalendarId == calendarId
            && i.AcceptedAt == null && i.DeclinedAt == null && i.RevokedAt == null && i.ExpiresAt > now, ct).ConfigureAwait(false);
        if (pending.Count == 0 && await memberEmails.CountAsync(ct).ConfigureAwait(false) + open >= MaxMembers)
        {
            throw new ApiException(StatusCodes.Status422UnprocessableEntity, "TOO_MANY_MEMBERS",
                $"A calendar can have at most {MaxMembers} members.");
        }

        var invitation = pending.FirstOrDefault();
        if (invitation == null)
        {
            invitation = new CalendarInvitation
            {
                Id = Guid.CreateVersion7(),
                CalendarId = calendarId,
                InvitedEmail = address,
                InvitedByUserId = userId,
                CreatedAt = now,
            };
            db.CalendarInvitations.Add(invitation);
        }

        invitation.Role = role;
        invitation.ExpiresAt = now + InvitationLifetime;
        await db.SaveChangesAsync(ct).ConfigureAwait(false);

        try
        {
            await email.SendAsync(new EmailMessage(
                address,
                $"{inviter.DisplayName} приглашает вас в календарь «{calendar.Name}»",
                $"""
                Здравствуйте!

                {inviter.DisplayName} ({inviter.Email}) приглашает вас в календарь «{calendar.Name}» в WCalendar
                ({(role == Roles.Editor ? "можно добавлять и изменять события" : "только просмотр")}).

                Войдите в WCalendar с адресом {address} и откройте «Общие календари»:
                {app.Value.PublicBaseUrl.TrimEnd('/')}/shared

                Если у вас ещё нет аккаунта, зарегистрируйтесь с этим адресом и подтвердите его.
                Приглашение действует 14 дней.
                """), ct).ConfigureAwait(false);
        }
        catch (Exception e) when (e is not OperationCanceledException)
        {
            // The invitation stands; the invitee also sees it in the app.
            LogInvitationEmailFailed(log, e, calendarId);
        }

        return await Dtos(db.CalendarInvitations.Where(i => i.Id == invitation.Id)).FirstAsync(ct).ConfigureAwait(false);
    }

    public async Task RevokeAsync(Guid userId, Guid calendarId, Guid invitationId, CancellationToken ct)
    {
        await access.RequireAsync(userId, calendarId, Roles.Owner, ct).ConfigureAwait(false);
        var invitation = await db.CalendarInvitations
            .FirstOrDefaultAsync(i => i.Id == invitationId && i.CalendarId == calendarId, ct).ConfigureAwait(false)
            ?? throw ApiException.NotFound();
        if (invitation.AcceptedAt == null && invitation.RevokedAt == null)
        {
            invitation.RevokedAt = Now;
            await db.SaveChangesAsync(ct).ConfigureAwait(false);
        }
    }

    // ------------------------------------------------------------------ invitations (invitee)

    /// <summary>Pending invitations for the user's email (empty until the email is verified).</summary>
    public async Task<IReadOnlyList<InvitationDto>> MineAsync(Guid userId, CancellationToken ct)
    {
        var user = await db.Users.AsNoTracking().FirstAsync(u => u.Id == userId, ct).ConfigureAwait(false);
        if (user.EmailVerifiedAt == null)
        {
            return [];
        }

        var now = Now;
        var calendarIds = access.Memberships(userId).Select(m => m.CalendarId);
        return await Dtos(db.CalendarInvitations.Where(i => i.InvitedEmail == user.Email && i.AcceptedAt == null
                && i.DeclinedAt == null && i.RevokedAt == null && i.ExpiresAt > now
                && !calendarIds.Contains(i.CalendarId)))
            .ToListAsync(ct).ConfigureAwait(false);
    }

    /// <summary>
    /// Joins the calendar with the invited role. Accepting again returns the same membership.
    /// A member removed earlier gets their membership row back (it is unique per calendar).
    /// </summary>
    public async Task<CalendarMemberDto> AcceptAsync(Guid userId, Guid invitationId, CancellationToken ct)
    {
        var (invitation, user) = await InviteeAsync(userId, invitationId, ct).ConfigureAwait(false);
        var now = Now;
        var calendarLive = await db.Calendars
            .AnyAsync(c => c.Id == invitation.CalendarId && c.DeletedAt == null, ct).ConfigureAwait(false);
        var member = await db.CalendarMembers
            .FirstOrDefaultAsync(m => m.CalendarId == invitation.CalendarId && m.UserId == userId, ct).ConfigureAwait(false);
        if (invitation.AcceptedAt != null && member is { DeletedAt: null })
        {
            return new CalendarMemberDto(member.Id, userId, user.Email, user.DisplayName, member.Role, member.JoinedAt);
        }

        if (!calendarLive || invitation.AcceptedAt != null || invitation.DeclinedAt != null
            || invitation.RevokedAt != null || invitation.ExpiresAt <= now)
        {
            throw new ApiException(StatusCodes.Status410Gone, "INVITATION_EXPIRED",
                "This invitation is no longer valid. Ask the owner to invite you again.");
        }

        if (member == null)
        {
            member = new CalendarMember
            {
                Id = Guid.CreateVersion7(),
                CalendarId = invitation.CalendarId,
                UserId = userId,
                Role = invitation.Role,
                JoinedAt = now,
                CreatedAt = now,
                UpdatedAt = now,
                Version = 1,
            };
            db.CalendarMembers.Add(member);
        }
        else if (member.DeletedAt != null)
        {
            member.DeletedAt = null;
            member.Role = invitation.Role;
            member.JoinedAt = now;
            Versions.Touch(member, now);
        }

        invitation.AcceptedAt = now;
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return new CalendarMemberDto(member.Id, userId, user.Email, user.DisplayName, member.Role, member.JoinedAt);
    }

    public async Task DeclineAsync(Guid userId, Guid invitationId, CancellationToken ct)
    {
        var (invitation, _) = await InviteeAsync(userId, invitationId, ct).ConfigureAwait(false);
        if (invitation.AcceptedAt == null && invitation.DeclinedAt == null)
        {
            invitation.DeclinedAt = Now;
            await db.SaveChangesAsync(ct).ConfigureAwait(false);
        }
    }

    private async Task<(CalendarInvitation, User)> InviteeAsync(Guid userId, Guid invitationId, CancellationToken ct)
    {
        var user = await db.Users.AsNoTracking().FirstAsync(u => u.Id == userId, ct).ConfigureAwait(false);
        var invitation = await db.CalendarInvitations.FirstOrDefaultAsync(i => i.Id == invitationId, ct).ConfigureAwait(false);
        if (invitation == null || invitation.InvitedEmail != user.Email)
        {
            throw ApiException.NotFound();
        }

        if (user.EmailVerifiedAt == null)
        {
            throw new ApiException(StatusCodes.Status403Forbidden, "EMAIL_NOT_VERIFIED",
                "Verify your email to accept invitations.");
        }

        return (invitation, user);
    }

    // ------------------------------------------------------------------ helpers

    [LoggerMessage(Level = LogLevel.Warning, Message = "Invitation email for calendar {CalendarId} could not be sent.")]
    private static partial void LogInvitationEmailFailed(ILogger logger, Exception exception, Guid calendarId);

    private async Task<CalendarMember> LiveMemberAsync(Guid calendarId, Guid memberUserId, CancellationToken ct) =>
        await db.CalendarMembers
            .FirstOrDefaultAsync(m => m.CalendarId == calendarId && m.UserId == memberUserId && m.DeletedAt == null, ct)
            .ConfigureAwait(false) ?? throw ApiException.NotFound();

    private IQueryable<InvitationDto> Dtos(IQueryable<CalendarInvitation> query) =>
        query
            .OrderBy(i => i.CreatedAt)
            .Join(db.Calendars, i => i.CalendarId, c => c.Id, (i, c) => new { i, c })
            .Join(db.Users, x => x.i.InvitedByUserId, u => u.Id, (x, u) => new InvitationDto(
                x.i.Id, x.c.Id, x.c.Name, x.c.ColorHex, x.i.InvitedEmail, x.i.Role,
                u.DisplayName, u.Email, x.i.ExpiresAt, x.i.CreatedAt))
            .AsNoTracking();

    private static string GuestRole(Patch body)
    {
        var role = body.Text("role", 16)?.ToUpperInvariant();
        return role is Roles.Editor or Roles.Viewer
            ? role
            : throw ApiException.Invalid("role", "Use EDITOR or VIEWER.");
    }

    private static string NormalizeEmail(string? value)
    {
        var normalized = (value ?? "").Trim().ToLowerInvariant();
        return normalized.Length is > 0 and <= 320 && MailAddress.TryCreate(normalized, out var parsed)
            && parsed.Address == normalized
            ? normalized
            : throw ApiException.Invalid("email", "Enter a valid email address.");
    }
}

public static class SharingEndpoints
{
    public static void MapSharing(this RouteGroupBuilder api)
    {
        ArgumentNullException.ThrowIfNull(api);
        var calendars = api.MapGroup("/calendars/{calendarId:guid}").WithTags("Sharing");

        calendars.MapGet("/members", async (Guid calendarId, ClaimsPrincipal user, SharingService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.MembersAsync(user.UserId(), calendarId, ct).ConfigureAwait(false)));

        calendars.MapPatch("/members/{memberUserId:guid}", async (Guid calendarId, Guid memberUserId, JsonElement body,
                ClaimsPrincipal user, SharingService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.ChangeRoleAsync(user.UserId(), calendarId, memberUserId, body, ct).ConfigureAwait(false)));

        calendars.MapDelete("/members/{memberUserId:guid}", async (Guid calendarId, Guid memberUserId,
            ClaimsPrincipal user, SharingService svc, CancellationToken ct) =>
        {
            await svc.RemoveAsync(user.UserId(), calendarId, memberUserId, ct).ConfigureAwait(false);
            return TypedResults.NoContent();
        });

        calendars.MapGet("/invitations", async (Guid calendarId, ClaimsPrincipal user, SharingService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.PendingForCalendarAsync(user.UserId(), calendarId, ct).ConfigureAwait(false)));

        calendars.MapPost("/invitations", async (Guid calendarId, JsonElement body, ClaimsPrincipal user, SharingService svc, CancellationToken ct) =>
            TypedResults.Created((string?)null, await svc.InviteAsync(user.UserId(), calendarId, body, ct).ConfigureAwait(false)))
            .RequireRateLimiting(RateLimits.Invitations);

        calendars.MapDelete("/invitations/{invitationId:guid}", async (Guid calendarId, Guid invitationId,
            ClaimsPrincipal user, SharingService svc, CancellationToken ct) =>
        {
            await svc.RevokeAsync(user.UserId(), calendarId, invitationId, ct).ConfigureAwait(false);
            return TypedResults.NoContent();
        });

        var mine = api.MapGroup("/invitations").WithTags("Sharing");

        mine.MapGet("", async (ClaimsPrincipal user, SharingService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.MineAsync(user.UserId(), ct).ConfigureAwait(false)));

        mine.MapPost("/{invitationId:guid}/accept", async (Guid invitationId, ClaimsPrincipal user, SharingService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.AcceptAsync(user.UserId(), invitationId, ct).ConfigureAwait(false)));

        mine.MapPost("/{invitationId:guid}/decline", async (Guid invitationId, ClaimsPrincipal user, SharingService svc, CancellationToken ct) =>
        {
            await svc.DeclineAsync(user.UserId(), invitationId, ct).ConfigureAwait(false);
            return TypedResults.NoContent();
        });
    }
}
