using System.Net;
using System.Text.Json.Nodes;
using Microsoft.EntityFrameworkCore;

namespace WCalendar.Api.Tests;

/// <summary>Moves the global purge watermark, so it must not run beside tests that read the feed.</summary>
[CollectionDefinition(nameof(GlobalSyncState), DisableParallelization = true)]
public sealed class GlobalSyncState;

[Collection(nameof(GlobalSyncState))]
public sealed class CursorExpiryTests(DatabaseFixture database)
{
    [Fact]
    public async Task Cursors_older_than_the_purged_feed_expire()
    {
        using var user = await TestUser.RegisterAsync(database.Require());
        var cursor = (await user.GetJsonAsync("/api/v1/sync/changes?afterCursor=0"))["nextCursor"]!.GetValue<long>();
        user.Db(db => db.SyncStates.Where(s => s.Id == 1)
            .ExecuteUpdate(s => s.SetProperty(x => x.PurgedThroughCursor, cursor)));
        try
        {
            using var expired = await user.Client.GetAsync(new Uri($"/api/v1/sync/changes?afterCursor={cursor - 1}", UriKind.Relative), TestContext.Current.CancellationToken);
            Assert.Equal(HttpStatusCode.Gone, expired.StatusCode);
            Assert.Equal("CURSOR_EXPIRED", JsonNode.Parse(await expired.Content.ReadAsStringAsync(TestContext.Current.CancellationToken)).Code());
            using var fine = await user.Client.GetAsync(new Uri($"/api/v1/sync/changes?afterCursor={cursor}", UriKind.Relative), TestContext.Current.CancellationToken);
            Assert.Equal(HttpStatusCode.OK, fine.StatusCode);
        }
        finally
        {
            user.Db(db => db.SyncStates.Where(s => s.Id == 1).ExecuteUpdate(s => s.SetProperty(x => x.PurgedThroughCursor, 0L)));
        }
    }
}
