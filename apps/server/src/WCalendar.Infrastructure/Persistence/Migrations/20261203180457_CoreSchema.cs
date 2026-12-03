using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace WCalendar.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class CoreSchema : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.EnsureSchema(
                name: "wcal");

            migrationBuilder.CreateTable(
                name: "users",
                schema: "wcal",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    email = table.Column<string>(type: "character varying(320)", maxLength: 320, nullable: false),
                    password_hash = table.Column<string>(type: "text", nullable: false),
                    email_verified_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    display_name = table.Column<string>(type: "character varying(100)", maxLength: 100, nullable: false),
                    avatar_url = table.Column<string>(type: "text", nullable: true),
                    timezone = table.Column<string>(type: "character varying(64)", maxLength: 64, nullable: false),
                    locale = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    created_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    updated_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_users", x => x.id);
                    table.CheckConstraint("ck_users_email_normalized", "email = lower(btrim(email))");
                });

            migrationBuilder.CreateTable(
                name: "calendars",
                schema: "wcal",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    owner_user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    name = table.Column<string>(type: "character varying(100)", maxLength: 100, nullable: false),
                    description = table.Column<string>(type: "character varying(1000)", maxLength: 1000, nullable: true),
                    color_hex = table.Column<string>(type: "character varying(7)", maxLength: 7, nullable: false),
                    timezone = table.Column<string>(type: "character varying(64)", maxLength: 64, nullable: true),
                    is_default = table.Column<bool>(type: "boolean", nullable: false),
                    is_archived = table.Column<bool>(type: "boolean", nullable: false),
                    created_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    updated_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    version = table.Column<long>(type: "bigint", nullable: false),
                    deleted_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_calendars", x => x.id);
                    table.ForeignKey(
                        name: "fk_calendars_users_owner_user_id",
                        column: x => x.owner_user_id,
                        principalSchema: "wcal",
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "categories",
                schema: "wcal",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    name = table.Column<string>(type: "character varying(60)", maxLength: 60, nullable: false),
                    color_hex = table.Column<string>(type: "character varying(7)", maxLength: 7, nullable: false),
                    icon_key = table.Column<string>(type: "character varying(40)", maxLength: 40, nullable: true),
                    sort_order = table.Column<int>(type: "integer", nullable: false),
                    is_default = table.Column<bool>(type: "boolean", nullable: false),
                    created_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    updated_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    version = table.Column<long>(type: "bigint", nullable: false),
                    deleted_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_categories", x => x.id);
                    table.ForeignKey(
                        name: "fk_categories_users_user_id",
                        column: x => x.user_id,
                        principalSchema: "wcal",
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "refresh_sessions",
                schema: "wcal",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    token_hash = table.Column<string>(type: "text", nullable: false),
                    device_name = table.Column<string>(type: "character varying(100)", maxLength: 100, nullable: true),
                    expires_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    revoked_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    replaced_by_session_id = table.Column<Guid>(type: "uuid", nullable: true),
                    created_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    signed_in_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_refresh_sessions", x => x.id);
                    table.ForeignKey(
                        name: "fk_refresh_sessions_users_user_id",
                        column: x => x.user_id,
                        principalSchema: "wcal",
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "sync_mutations",
                schema: "wcal",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    client_mutation_id = table.Column<Guid>(type: "uuid", nullable: false),
                    entity_type = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    entity_id = table.Column<Guid>(type: "uuid", nullable: true),
                    operation = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    result_status = table.Column<int>(type: "integer", nullable: false),
                    result_json = table.Column<string>(type: "jsonb", nullable: true),
                    created_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_sync_mutations", x => x.id);
                    table.ForeignKey(
                        name: "fk_sync_mutations_users_user_id",
                        column: x => x.user_id,
                        principalSchema: "wcal",
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "user_tokens",
                schema: "wcal",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    purpose = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    token_hash = table.Column<string>(type: "text", nullable: false),
                    expires_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    used_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    created_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_user_tokens", x => x.id);
                    table.ForeignKey(
                        name: "fk_user_tokens_users_user_id",
                        column: x => x.user_id,
                        principalSchema: "wcal",
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "calendar_members",
                schema: "wcal",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    calendar_id = table.Column<Guid>(type: "uuid", nullable: false),
                    user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    role = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    joined_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    created_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    updated_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    version = table.Column<long>(type: "bigint", nullable: false),
                    deleted_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_calendar_members", x => x.id);
                    table.CheckConstraint("ck_calendar_members_role", "role IN ('OWNER','EDITOR','VIEWER')");
                    table.ForeignKey(
                        name: "fk_calendar_members_calendars_calendar_id",
                        column: x => x.calendar_id,
                        principalSchema: "wcal",
                        principalTable: "calendars",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "fk_calendar_members_users_user_id",
                        column: x => x.user_id,
                        principalSchema: "wcal",
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "tasks",
                schema: "wcal",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    calendar_id = table.Column<Guid>(type: "uuid", nullable: true),
                    title = table.Column<string>(type: "character varying(300)", maxLength: 300, nullable: false),
                    notes = table.Column<string>(type: "character varying(10000)", maxLength: 10000, nullable: true),
                    due_at_utc = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    due_has_time = table.Column<bool>(type: "boolean", nullable: false),
                    timezone_id = table.Column<string>(type: "character varying(64)", maxLength: 64, nullable: false),
                    priority = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    completed_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    created_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    updated_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    version = table.Column<long>(type: "bigint", nullable: false),
                    deleted_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_tasks", x => x.id);
                    table.CheckConstraint("ck_tasks_priority", "priority IN ('LOW','NORMAL','HIGH')");
                    table.ForeignKey(
                        name: "fk_tasks_calendars_calendar_id",
                        column: x => x.calendar_id,
                        principalSchema: "wcal",
                        principalTable: "calendars",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "fk_tasks_users_user_id",
                        column: x => x.user_id,
                        principalSchema: "wcal",
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "events",
                schema: "wcal",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    calendar_id = table.Column<Guid>(type: "uuid", nullable: false),
                    created_by_user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    updated_by_user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    title = table.Column<string>(type: "character varying(300)", maxLength: 300, nullable: false),
                    description = table.Column<string>(type: "character varying(10000)", maxLength: 10000, nullable: true),
                    location = table.Column<string>(type: "character varying(500)", maxLength: 500, nullable: true),
                    url = table.Column<string>(type: "character varying(2000)", maxLength: 2000, nullable: true),
                    start_at_utc = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    end_at_utc = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    start_date = table.Column<DateOnly>(type: "date", nullable: true),
                    end_date_exclusive = table.Column<DateOnly>(type: "date", nullable: true),
                    timezone_id = table.Column<string>(type: "character varying(64)", maxLength: 64, nullable: false),
                    is_all_day = table.Column<bool>(type: "boolean", nullable: false),
                    category_id = table.Column<Guid>(type: "uuid", nullable: true),
                    category_name = table.Column<string>(type: "character varying(60)", maxLength: 60, nullable: true),
                    category_color_hex = table.Column<string>(type: "character varying(7)", maxLength: 7, nullable: true),
                    color_override_hex = table.Column<string>(type: "character varying(7)", maxLength: 7, nullable: true),
                    recurrence_rule = table.Column<string>(type: "character varying(500)", maxLength: 500, nullable: true),
                    series_event_id = table.Column<Guid>(type: "uuid", nullable: true),
                    original_instance_key = table.Column<string>(type: "character varying(40)", maxLength: 40, nullable: true),
                    status = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    visibility = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    created_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    updated_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    version = table.Column<long>(type: "bigint", nullable: false),
                    deleted_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_events", x => x.id);
                    table.CheckConstraint("ck_events_end_after_start", "(is_all_day AND end_date_exclusive > start_date) OR (NOT is_all_day AND end_at_utc >= start_at_utc)");
                    table.CheckConstraint("ck_events_override_key", "(series_event_id IS NULL) = (original_instance_key IS NULL)");
                    table.CheckConstraint("ck_events_override_not_series", "series_event_id IS NULL OR recurrence_rule IS NULL");
                    table.CheckConstraint("ck_events_status", "status IN ('CONFIRMED','TENTATIVE','CANCELLED')");
                    table.CheckConstraint("ck_events_timing", "(is_all_day AND start_date IS NOT NULL AND end_date_exclusive IS NOT NULL AND start_at_utc IS NULL AND end_at_utc IS NULL) OR (NOT is_all_day AND start_at_utc IS NOT NULL AND end_at_utc IS NOT NULL AND start_date IS NULL AND end_date_exclusive IS NULL)");
                    table.CheckConstraint("ck_events_visibility", "visibility IN ('DEFAULT','PRIVATE')");
                    table.ForeignKey(
                        name: "fk_events_calendars_calendar_id",
                        column: x => x.calendar_id,
                        principalSchema: "wcal",
                        principalTable: "calendars",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "fk_events_categories_category_id",
                        column: x => x.category_id,
                        principalSchema: "wcal",
                        principalTable: "categories",
                        principalColumn: "id",
                        onDelete: ReferentialAction.SetNull);
                    table.ForeignKey(
                        name: "fk_events_events_series_event_id",
                        column: x => x.series_event_id,
                        principalSchema: "wcal",
                        principalTable: "events",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "event_exclusions",
                schema: "wcal",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    series_event_id = table.Column<Guid>(type: "uuid", nullable: false),
                    original_instance_key = table.Column<string>(type: "character varying(40)", maxLength: 40, nullable: false),
                    created_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    updated_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    version = table.Column<long>(type: "bigint", nullable: false),
                    deleted_at = table.Column<DateTime>(type: "timestamp with time zone", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_event_exclusions", x => x.id);
                    table.ForeignKey(
                        name: "fk_event_exclusions_events_series_event_id",
                        column: x => x.series_event_id,
                        principalSchema: "wcal",
                        principalTable: "events",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "reminders",
                schema: "wcal",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    event_id = table.Column<Guid>(type: "uuid", nullable: false),
                    minutes_before = table.Column<int>(type: "integer", nullable: false),
                    channel = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    is_enabled = table.Column<bool>(type: "boolean", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_reminders", x => x.id);
                    table.CheckConstraint("ck_reminders_channel", "channel IN ('PUSH_LOCAL','EMAIL','IN_APP')");
                    table.CheckConstraint("ck_reminders_minutes", "minutes_before >= 0");
                    table.ForeignKey(
                        name: "fk_reminders_events_event_id",
                        column: x => x.event_id,
                        principalSchema: "wcal",
                        principalTable: "events",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "ix_calendar_members_calendar_id_user_id",
                schema: "wcal",
                table: "calendar_members",
                columns: new[] { "calendar_id", "user_id" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "ix_calendar_members_user_id",
                schema: "wcal",
                table: "calendar_members",
                column: "user_id");

            migrationBuilder.CreateIndex(
                name: "ix_calendars_owner_user_id",
                schema: "wcal",
                table: "calendars",
                column: "owner_user_id");

            migrationBuilder.CreateIndex(
                name: "ix_categories_user_id",
                schema: "wcal",
                table: "categories",
                column: "user_id");

            migrationBuilder.CreateIndex(
                name: "ix_event_exclusions_series_event_id_original_instance_key",
                schema: "wcal",
                table: "event_exclusions",
                columns: new[] { "series_event_id", "original_instance_key" },
                unique: true,
                filter: "deleted_at IS NULL");

            migrationBuilder.CreateIndex(
                name: "ix_events_calendar_id_start_at_utc",
                schema: "wcal",
                table: "events",
                columns: new[] { "calendar_id", "start_at_utc" });

            migrationBuilder.CreateIndex(
                name: "ix_events_calendar_id_start_date",
                schema: "wcal",
                table: "events",
                columns: new[] { "calendar_id", "start_date" });

            migrationBuilder.CreateIndex(
                name: "ix_events_category_id",
                schema: "wcal",
                table: "events",
                column: "category_id");

            migrationBuilder.CreateIndex(
                name: "ix_events_series_event_id_original_instance_key",
                schema: "wcal",
                table: "events",
                columns: new[] { "series_event_id", "original_instance_key" },
                unique: true,
                filter: "series_event_id IS NOT NULL AND deleted_at IS NULL");

            migrationBuilder.CreateIndex(
                name: "ix_refresh_sessions_token_hash",
                schema: "wcal",
                table: "refresh_sessions",
                column: "token_hash",
                unique: true);

            migrationBuilder.CreateIndex(
                name: "ix_refresh_sessions_user_id",
                schema: "wcal",
                table: "refresh_sessions",
                column: "user_id");

            migrationBuilder.CreateIndex(
                name: "ix_reminders_event_id",
                schema: "wcal",
                table: "reminders",
                column: "event_id");

            migrationBuilder.CreateIndex(
                name: "ix_sync_mutations_user_id_client_mutation_id",
                schema: "wcal",
                table: "sync_mutations",
                columns: new[] { "user_id", "client_mutation_id" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "ix_tasks_calendar_id",
                schema: "wcal",
                table: "tasks",
                column: "calendar_id");

            migrationBuilder.CreateIndex(
                name: "ix_tasks_user_id",
                schema: "wcal",
                table: "tasks",
                column: "user_id");

            migrationBuilder.CreateIndex(
                name: "ix_user_tokens_token_hash",
                schema: "wcal",
                table: "user_tokens",
                column: "token_hash",
                unique: true);

            migrationBuilder.CreateIndex(
                name: "ix_user_tokens_user_id_purpose",
                schema: "wcal",
                table: "user_tokens",
                columns: new[] { "user_id", "purpose" });

            migrationBuilder.CreateIndex(
                name: "ix_users_email",
                schema: "wcal",
                table: "users",
                column: "email",
                unique: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "calendar_members",
                schema: "wcal");

            migrationBuilder.DropTable(
                name: "event_exclusions",
                schema: "wcal");

            migrationBuilder.DropTable(
                name: "refresh_sessions",
                schema: "wcal");

            migrationBuilder.DropTable(
                name: "reminders",
                schema: "wcal");

            migrationBuilder.DropTable(
                name: "sync_mutations",
                schema: "wcal");

            migrationBuilder.DropTable(
                name: "tasks",
                schema: "wcal");

            migrationBuilder.DropTable(
                name: "user_tokens",
                schema: "wcal");

            migrationBuilder.DropTable(
                name: "events",
                schema: "wcal");

            migrationBuilder.DropTable(
                name: "calendars",
                schema: "wcal");

            migrationBuilder.DropTable(
                name: "categories",
                schema: "wcal");

            migrationBuilder.DropTable(
                name: "users",
                schema: "wcal");
        }
    }
}
