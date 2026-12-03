using System.Net;
using System.Text.Json.Nodes;

namespace WCalendar.Api.Tests;

public sealed class SharingTests(DatabaseFixture database)
{
    private ApiFactory Factory => database.Require();

    private static async Task<JsonNode> FeedAsync(TestUser user, long after = 0) =>
        await user.GetJsonAsync($"/api/v1/sync/changes?afterCursor={after}");

    [Fact]
    public async Task Invite_accept_change_role_and_remove()
    {
        using var owner = await TestUser.RegisterAsync(Factory, "Мама");
        using var kid = await TestUser.RegisterAsync(Factory, "Сын");
        var calendar = await owner.OkAsync(HttpMethod.Post, "/api/v1/calendars", new { name = "Семья", colorHex = "#20A66A" });
        var calendarId = calendar.IdOf();

        // Unverified owners cannot invite.
        var (unverified, error) = await owner.SendAsync(HttpMethod.Post, $"/api/v1/calendars/{calendarId}/invitations",
            new { email = kid.Email, role = "EDITOR" });
        Assert.Equal(HttpStatusCode.Forbidden, unverified);
        Assert.Equal("EMAIL_NOT_VERIFIED", error.Code());

        owner.Verify();
        var invitation = await owner.OkAsync(HttpMethod.Post, $"/api/v1/calendars/{calendarId}/invitations",
            new { email = kid.Email.ToUpperInvariant(), role = "editor" });
        Assert.Equal(kid.Email, invitation.Str("invitedEmail"));
        Assert.Equal("EDITOR", invitation.Str("role"));
        Assert.Contains(Factory.Emails.Sent, m => m.To == kid.Email && m.Subject.Contains("Семья", StringComparison.Ordinal));

        // Inviting again renews the same invitation.
        var again = await owner.OkAsync(HttpMethod.Post, $"/api/v1/calendars/{calendarId}/invitations",
            new { email = kid.Email, role = "VIEWER" });
        Assert.Equal(invitation.IdOf(), again.IdOf());
        Assert.Single((await owner.GetJsonAsync($"/api/v1/calendars/{calendarId}/invitations")).AsArray());

        // The invitee sees it only with a verified email.
        Assert.Empty((await kid.GetJsonAsync("/api/v1/invitations")).AsArray());
        var (notVerified, _) = await kid.SendAsync(HttpMethod.Post, $"/api/v1/invitations/{invitation.IdOf()}/accept");
        Assert.Equal(HttpStatusCode.Forbidden, notVerified);
        kid.Verify();
        var mine = (await kid.GetJsonAsync("/api/v1/invitations")).AsArray();
        Assert.Equal("Семья", mine.Single()!.Str("calendarName"));
        Assert.Equal("Мама", mine.Single()!.Str("invitedByName"));

        var cursor = (await FeedAsync(kid))["nextCursor"]!.GetValue<long>();
        var member = await kid.OkAsync(HttpMethod.Post, $"/api/v1/invitations/{invitation.IdOf()}/accept");
        Assert.Equal("VIEWER", member.Str("role"));
        var replay = await kid.OkAsync(HttpMethod.Post, $"/api/v1/invitations/{invitation.IdOf()}/accept");
        Assert.Equal(member.IdOf(), replay.IdOf());

        // The new member's devices learn about it through the feed, and see the calendar.
        var changes = (await FeedAsync(kid, cursor))["changes"]!.AsArray();
        Assert.Contains(changes, c => c!.Str("entityType") == "calendarMember" && c!.Str("operation") == "UPSERT");
        Assert.Contains((await kid.GetJsonAsync("/api/v1/calendars")).AsArray(), c => c!.IdOf() == calendarId);
        Assert.Empty((await kid.GetJsonAsync("/api/v1/invitations")).AsArray());

        var members = (await kid.GetJsonAsync($"/api/v1/calendars/{calendarId}/members")).AsArray();
        Assert.Equal(["OWNER", "VIEWER"], members.Select(m => m!.Str("role")));
        Assert.Equal(kid.Email, members[1]!.Str("email"));

        // A viewer cannot add events; promoted to editor they can.
        var eventBody = new
        {
            calendarId,
            title = "Ужин",
            startAt = "2026-12-10T17:00:00Z",
            endAt = "2026-12-10T18:00:00Z",
            timezoneId = "Europe/Berlin",
        };
        Assert.Equal(HttpStatusCode.Forbidden, (await kid.SendAsync(HttpMethod.Post, "/api/v1/events", eventBody)).Status);
        var (viewerManages, _) = await kid.SendAsync(HttpMethod.Patch, $"/api/v1/calendars/{calendarId}/members/{kid.Id}", new { role = "EDITOR" });
        Assert.Equal(HttpStatusCode.Forbidden, viewerManages);
        var promoted = await owner.OkAsync(HttpMethod.Patch, $"/api/v1/calendars/{calendarId}/members/{kid.Id}", new { role = "EDITOR" });
        Assert.Equal("EDITOR", promoted.Str("role"));
        await kid.OkAsync(HttpMethod.Post, "/api/v1/events", eventBody);

        var (ownerRole, ownerError) = await owner.SendAsync(HttpMethod.Patch, $"/api/v1/calendars/{calendarId}/members/{owner.Id}", new { role = "VIEWER" });
        Assert.Equal(HttpStatusCode.UnprocessableEntity, ownerRole);
        Assert.Equal("OWNER_ROLE", ownerError.Code());

        // Removal: the member loses access and gets a DELETE in their feed.
        cursor = (await FeedAsync(kid))["nextCursor"]!.GetValue<long>();
        Assert.Equal(HttpStatusCode.NoContent, (await owner.SendAsync(HttpMethod.Delete, $"/api/v1/calendars/{calendarId}/members/{kid.Id}")).Status);
        changes = (await FeedAsync(kid, cursor))["changes"]!.AsArray();
        Assert.Contains(changes, c => c!.Str("entityType") == "calendarMember" && c!.Str("operation") == "DELETE");
        Assert.DoesNotContain((await kid.GetJsonAsync("/api/v1/calendars")).AsArray(), c => c!.IdOf() == calendarId);

        // An accepted invitation cannot be used again; a new one restores the membership row.
        var (used, usedError) = await kid.SendAsync(HttpMethod.Post, $"/api/v1/invitations/{invitation.IdOf()}/accept");
        Assert.Equal(HttpStatusCode.Gone, used);
        Assert.Equal("INVITATION_EXPIRED", usedError.Code());
        var second = await owner.OkAsync(HttpMethod.Post, $"/api/v1/calendars/{calendarId}/invitations", new { email = kid.Email, role = "VIEWER" });
        var back = await kid.OkAsync(HttpMethod.Post, $"/api/v1/invitations/{second.IdOf()}/accept");
        Assert.Equal(member.IdOf(), back.IdOf());
    }

    [Fact]
    public async Task Decline_revoke_leave_and_validation()
    {
        using var owner = await TestUser.RegisterAsync(Factory, "Анна");
        using var guest = await TestUser.RegisterAsync(Factory, "Борис");
        owner.Verify();
        guest.Verify();
        var calendarId = (await owner.OkAsync(HttpMethod.Post, "/api/v1/calendars", new { name = "Дача", colorHex = "#E58A19" })).IdOf();
        var invitations = $"/api/v1/calendars/{calendarId}/invitations";

        Assert.Equal(HttpStatusCode.UnprocessableEntity, (await owner.SendAsync(HttpMethod.Post, invitations, new { email = "not-an-email", role = "VIEWER" })).Status);
        Assert.Equal(HttpStatusCode.UnprocessableEntity, (await owner.SendAsync(HttpMethod.Post, invitations, new { email = guest.Email, role = "OWNER" })).Status);
        Assert.Equal(HttpStatusCode.UnprocessableEntity, (await owner.SendAsync(HttpMethod.Post, invitations, new { email = owner.Email, role = "VIEWER" })).Status);
        Assert.Equal(HttpStatusCode.NotFound, (await guest.SendAsync(HttpMethod.Post, invitations, new { email = owner.Email, role = "VIEWER" })).Status);

        // Decline.
        var first = await owner.OkAsync(HttpMethod.Post, invitations, new { email = guest.Email, role = "VIEWER" });
        Assert.Equal(HttpStatusCode.NoContent, (await guest.SendAsync(HttpMethod.Post, $"/api/v1/invitations/{first.IdOf()}/decline")).Status);
        Assert.Empty((await guest.GetJsonAsync("/api/v1/invitations")).AsArray());
        Assert.Empty((await owner.GetJsonAsync(invitations)).AsArray());

        // Revoke.
        var second = await owner.OkAsync(HttpMethod.Post, invitations, new { email = guest.Email, role = "VIEWER" });
        Assert.Equal(HttpStatusCode.NoContent, (await owner.SendAsync(HttpMethod.Delete, $"{invitations}/{second.IdOf()}")).Status);
        Assert.Equal(HttpStatusCode.Gone, (await guest.SendAsync(HttpMethod.Post, $"/api/v1/invitations/{second.IdOf()}/accept")).Status);

        // Someone else cannot use an invitation sent to another address.
        using var stranger = await TestUser.RegisterAsync(Factory);
        stranger.Verify();
        var third = await owner.OkAsync(HttpMethod.Post, invitations, new { email = guest.Email, role = "EDITOR" });
        Assert.Equal(HttpStatusCode.NotFound, (await stranger.SendAsync(HttpMethod.Post, $"/api/v1/invitations/{third.IdOf()}/accept")).Status);

        // Already a member → 409; leaving works; the owner cannot leave.
        await guest.OkAsync(HttpMethod.Post, $"/api/v1/invitations/{third.IdOf()}/accept");
        var (dup, dupError) = await owner.SendAsync(HttpMethod.Post, invitations, new { email = guest.Email, role = "VIEWER" });
        Assert.Equal(HttpStatusCode.Conflict, dup);
        Assert.Equal("ALREADY_MEMBER", dupError.Code());
        Assert.Equal(HttpStatusCode.NoContent, (await guest.SendAsync(HttpMethod.Delete, $"/api/v1/calendars/{calendarId}/members/{guest.Id}")).Status);
        var (ownerLeaves, leaveError) = await owner.SendAsync(HttpMethod.Delete, $"/api/v1/calendars/{calendarId}/members/{owner.Id}");
        Assert.Equal(HttpStatusCode.UnprocessableEntity, ownerLeaves);
        Assert.Equal("OWNER_CANNOT_LEAVE", leaveError.Code());
    }
}
