using System;
using Microsoft.EntityFrameworkCore.Migrations;
using Npgsql.EntityFrameworkCore.PostgreSQL.Metadata;

#nullable disable

namespace WCalendar.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class SyncFeed : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "sync_changes",
                schema: "wcal",
                columns: table => new
                {
                    cursor = table.Column<long>(type: "bigint", nullable: false)
                        .Annotation("Npgsql:ValueGenerationStrategy", NpgsqlValueGenerationStrategy.IdentityAlwaysColumn),
                    scope_type = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    scope_id = table.Column<Guid>(type: "uuid", nullable: false),
                    entity_type = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    entity_id = table.Column<Guid>(type: "uuid", nullable: false),
                    operation = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    entity_version = table.Column<long>(type: "bigint", nullable: false),
                    changed_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_sync_changes", x => x.cursor);
                    table.CheckConstraint("ck_sync_changes_operation", "operation IN ('UPSERT','DELETE')");
                    table.CheckConstraint("ck_sync_changes_scope", "scope_type IN ('USER','CALENDAR')");
                });

            migrationBuilder.CreateTable(
                name: "sync_state",
                schema: "wcal",
                columns: table => new
                {
                    id = table.Column<int>(type: "integer", nullable: false),
                    purged_through_cursor = table.Column<long>(type: "bigint", nullable: false),
                    last_purge_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_sync_state", x => x.id);
                });

            migrationBuilder.InsertData(
                schema: "wcal",
                table: "sync_state",
                columns: new[] { "id", "last_purge_at", "purged_through_cursor" },
                values: new object[] { 1, null, 0L });

            migrationBuilder.CreateIndex(
                name: "ix_sync_changes_changed_at",
                schema: "wcal",
                table: "sync_changes",
                column: "changed_at");

            migrationBuilder.CreateIndex(
                name: "ix_sync_changes_scope_type_scope_id_cursor",
                schema: "wcal",
                table: "sync_changes",
                columns: new[] { "scope_type", "scope_id", "cursor" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "sync_changes",
                schema: "wcal");

            migrationBuilder.DropTable(
                name: "sync_state",
                schema: "wcal");
        }
    }
}
