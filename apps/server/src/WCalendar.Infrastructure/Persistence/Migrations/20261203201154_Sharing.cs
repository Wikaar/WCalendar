using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace WCalendar.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class Sharing : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "calendar_invitations",
                schema: "wcal",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    calendar_id = table.Column<Guid>(type: "uuid", nullable: false),
                    invited_email = table.Column<string>(type: "character varying(320)", maxLength: 320, nullable: false),
                    invited_by_user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    role = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    expires_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    accepted_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    declined_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    revoked_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    created_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_calendar_invitations", x => x.id);
                    table.CheckConstraint("ck_calendar_invitations_role", "role IN ('EDITOR','VIEWER')");
                    table.ForeignKey(
                        name: "fk_calendar_invitations_calendars_calendar_id",
                        column: x => x.calendar_id,
                        principalSchema: "wcal",
                        principalTable: "calendars",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_calendar_invitations_users_invited_by_user_id",
                        column: x => x.invited_by_user_id,
                        principalSchema: "wcal",
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "google_connections",
                schema: "wcal",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    state_hash = table.Column<string>(type: "text", nullable: false),
                    access_token = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: true),
                    access_token_expires_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    created_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_google_connections", x => x.id);
                    table.ForeignKey(
                        name: "fk_google_connections_users_user_id",
                        column: x => x.user_id,
                        principalSchema: "wcal",
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "import_jobs",
                schema: "wcal",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    provider = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    status = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    target_calendar_id = table.Column<Guid>(type: "uuid", nullable: false),
                    source_calendar_name = table.Column<string>(type: "character varying(300)", maxLength: 300, nullable: true),
                    started_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    completed_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    summary_json = table.Column<string>(type: "jsonb", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_import_jobs", x => x.id);
                    table.CheckConstraint("ck_import_jobs_provider", "provider IN ('ICS','GOOGLE')");
                    table.CheckConstraint("ck_import_jobs_status", "status IN ('PREVIEW','RUNNING','COMPLETED','FAILED')");
                    table.ForeignKey(
                        name: "fk_import_jobs_calendars_target_calendar_id",
                        column: x => x.target_calendar_id,
                        principalSchema: "wcal",
                        principalTable: "calendars",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_import_jobs_users_user_id",
                        column: x => x.user_id,
                        principalSchema: "wcal",
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "imported_event_sources",
                schema: "wcal",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    event_id = table.Column<Guid>(type: "uuid", nullable: false),
                    provider = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    provider_calendar_id = table.Column<string>(type: "character varying(500)", maxLength: 500, nullable: false),
                    provider_event_id = table.Column<string>(type: "character varying(1100)", maxLength: 1100, nullable: false),
                    target_calendar_id = table.Column<Guid>(type: "uuid", nullable: false),
                    import_job_id = table.Column<Guid>(type: "uuid", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_imported_event_sources", x => x.id);
                    table.ForeignKey(
                        name: "fk_imported_event_sources_events_event_id",
                        column: x => x.event_id,
                        principalSchema: "wcal",
                        principalTable: "events",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_imported_event_sources_import_jobs_import_job_id",
                        column: x => x.import_job_id,
                        principalSchema: "wcal",
                        principalTable: "import_jobs",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "ix_calendar_invitations_calendar_id",
                schema: "wcal",
                table: "calendar_invitations",
                column: "calendar_id");

            migrationBuilder.CreateIndex(
                name: "ix_calendar_invitations_invited_by_user_id",
                schema: "wcal",
                table: "calendar_invitations",
                column: "invited_by_user_id");

            migrationBuilder.CreateIndex(
                name: "ix_calendar_invitations_invited_email",
                schema: "wcal",
                table: "calendar_invitations",
                column: "invited_email");

            migrationBuilder.CreateIndex(
                name: "ix_google_connections_state_hash",
                schema: "wcal",
                table: "google_connections",
                column: "state_hash",
                unique: true);

            migrationBuilder.CreateIndex(
                name: "ix_google_connections_user_id",
                schema: "wcal",
                table: "google_connections",
                column: "user_id");

            migrationBuilder.CreateIndex(
                name: "ix_import_jobs_target_calendar_id",
                schema: "wcal",
                table: "import_jobs",
                column: "target_calendar_id");

            migrationBuilder.CreateIndex(
                name: "ix_import_jobs_user_id",
                schema: "wcal",
                table: "import_jobs",
                column: "user_id");

            migrationBuilder.CreateIndex(
                name: "ix_imported_event_sources_event_id",
                schema: "wcal",
                table: "imported_event_sources",
                column: "event_id");

            migrationBuilder.CreateIndex(
                name: "ix_imported_event_sources_import_job_id",
                schema: "wcal",
                table: "imported_event_sources",
                column: "import_job_id");

            migrationBuilder.CreateIndex(
                name: "ix_imported_event_sources_provider_provider_calendar_id_provider_event_id_target_calendar_id",
                schema: "wcal",
                table: "imported_event_sources",
                columns: new[] { "provider", "provider_calendar_id", "provider_event_id", "target_calendar_id" },
                unique: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "calendar_invitations",
                schema: "wcal");

            migrationBuilder.DropTable(
                name: "google_connections",
                schema: "wcal");

            migrationBuilder.DropTable(
                name: "imported_event_sources",
                schema: "wcal");

            migrationBuilder.DropTable(
                name: "import_jobs",
                schema: "wcal");
        }
    }
}
