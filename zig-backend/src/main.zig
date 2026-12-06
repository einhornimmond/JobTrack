const db = @import("db.zig");
const std = @import("std");
const sqlite = @import("sqlite");
const httpz = @import("httpz");
const Application = @import("Application.zig");
const StatusType = @import("StatusType.zig");
const ContactType = @import("ContactType.zig");
const applicationTableName = @import("Application.zig").applicationTableName;
const statusTypeTableName = @import("StatusType.zig").statusTypeTableName;
const contactTypeTableName = @import("ContactType.zig").contactTypeTableName;
// embed static files
const indexHtml = @embedFile("./dist/index.html");
const appCss = @embedFile("./dist/app.css");
const appJs = @embedFile("./dist/app.js");
const favicon = @embedFile("./dist/favicon.ico");

const App = struct {
    db: *sqlite.Db,
    allocator: std.mem.Allocator,
    mutex: std.Thread.Mutex,
};

fn createDbRoute(
    comptime T: type,
    comptime query: []const u8,
) fn (*App, *httpz.Request, *httpz.Response) anyerror!void {
    return struct {
        fn route(app: *App, _: *httpz.Request, res: *httpz.Response) anyerror!void {
            app.mutex.lock();
            defer app.mutex.unlock();

            var stmt = try app.db.prepare(query);
            defer stmt.deinit();
            var arena = std.heap.ArenaAllocator.init(app.allocator);
            defer arena.deinit();
            const items = try stmt.all(T, arena.allocator(), .{}, .{});
            try res.json(items, .{});
        }
    }.route;
}

fn jsonMessage(res: *httpz.Response, status: u16, message: []const u8) !void {
    res.status = status;
    try res.json(.{ .message = message }, .{});
}

/// request body for POST/PUT /api/application, defaults mirror model/Application.ts
const ApplicationInput = struct {
    id: ?i32 = null,
    applying_date: []const u8,
    employer: []const u8,
    webpage: []const u8,
    position: []const u8,
    contact_person: []const u8 = "-",
    contact_person_gender: []const u8 = "m",
    acknowledgement_date: ?[]const u8 = null,
    interview_date: ?[]const u8 = null,
    declination_date: ?[]const u8 = null,
    acknowledged_occured: bool = false,
    interview_occured: bool = false,
    declination_occured: bool = false,
    contact_type_id: i32,
    status_id: i32,
};

/// ISO date or datetime string -> "YYYY-MM-DD", null -> "" (same as dateToDB in ApplicationRepository.ts)
fn dateToDB(date: ?[]const u8) error{InvalidDate}![]const u8 {
    const d = date orelse return "";
    if (d.len < 10) return error.InvalidDate;
    return d[0..10];
}

fn upsertApplication(app: *App, req: *httpz.Request, res: *httpz.Response) !void {
    const input = std.json.parseFromSliceLeaky(ApplicationInput, req.arena, req.body() orelse "", .{
        .ignore_unknown_fields = true,
    }) catch |err| return jsonMessage(res, 400, @errorName(err));

    const isUpdate = (input.id orelse 0) > 0;
    const values = .{
        dateToDB(input.applying_date) catch return jsonMessage(res, 400, "applying_date: invalid date"),
        input.employer,
        input.webpage,
        input.position,
        input.contact_person,
        input.contact_person_gender,
        dateToDB(input.acknowledgement_date) catch return jsonMessage(res, 400, "acknowledgement_date: invalid date"),
        dateToDB(input.interview_date) catch return jsonMessage(res, 400, "interview_date: invalid date"),
        dateToDB(input.declination_date) catch return jsonMessage(res, 400, "declination_date: invalid date"),
        input.acknowledged_occured,
        input.interview_occured,
        input.declination_occured,
        input.contact_type_id,
        input.status_id,
    };

    app.mutex.lock();
    defer app.mutex.unlock();
    if (isUpdate) {
        try app.db.exec("UPDATE " ++ applicationTableName ++ " SET applying_date = ?, employer = ?, webpage = ?, position = ?, contact_person = ?, contact_person_gender = ?, acknowledgement_date = ?, interview_date = ?, declination_date = ?, acknowledged_occured = ?, interview_occured = ?, declination_occured = ?, contact_type_id = ?, status_id = ? WHERE id = ?", .{}, values ++ .{input.id.?});
    } else {
        try app.db.exec("INSERT INTO " ++ applicationTableName ++ " (applying_date, employer, webpage, position, contact_person, contact_person_gender, acknowledgement_date, interview_date, declination_date, acknowledged_occured, interview_occured, declination_occured, contact_type_id, status_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)", .{}, values);
    }

    if (app.db.rowsAffected() == 1) {
        try jsonMessage(res, 201, if (isUpdate) "Application updated" else "Application added");
    } else {
        try jsonMessage(res, 400, if (isUpdate) "Failed to update application" else "Failed to add application");
    }
}

fn showApplication(app: *App, req: *httpz.Request, res: *httpz.Response) !void {
    const id = std.fmt.parseInt(i32, req.param("id").?, 10) catch return jsonMessage(res, 404, "Application not found");
    app.mutex.lock();
    defer app.mutex.unlock();
    const application = try app.db.oneAlloc(Application, res.arena, "SELECT * FROM " ++ applicationTableName ++ " WHERE id = ?", .{}, .{id});
    if (application) |a| {
        try res.json(a, .{});
    } else {
        try jsonMessage(res, 404, "Application not found");
    }
}

fn deleteApplication(app: *App, req: *httpz.Request, res: *httpz.Response) !void {
    const id = std.fmt.parseInt(i32, req.param("id").?, 10) catch return jsonMessage(res, 404, "Application not found");
    app.mutex.lock();
    defer app.mutex.unlock();
    try app.db.exec("DELETE FROM " ++ applicationTableName ++ " WHERE id = ?", .{}, .{id});
    if (app.db.rowsAffected() == 1) {
        try jsonMessage(res, 200, "Application deleted");
    } else {
        try jsonMessage(res, 404, "Application not found");
    }
}

/// POST/PUT for the simple {id, name} tables (status types, contact types)
fn createTypeUpsertRoute(
    comptime tableName: []const u8,
    comptime label: []const u8,
) fn (*App, *httpz.Request, *httpz.Response) anyerror!void {
    return struct {
        fn route(app: *App, req: *httpz.Request, res: *httpz.Response) anyerror!void {
            var input = std.json.parseFromSliceLeaky(struct { id: i64 = 0, name: []const u8 }, req.arena, req.body() orelse "", .{
                .ignore_unknown_fields = true,
            }) catch |err| return jsonMessage(res, 400, @errorName(err));
            const isUpdate = input.id > 0;

            app.mutex.lock();
            defer app.mutex.unlock();
            if (isUpdate) {
                try app.db.exec("UPDATE " ++ tableName ++ " SET name = ? WHERE id = ?", .{}, .{ input.name, input.id });
            } else {
                try app.db.exec("INSERT INTO " ++ tableName ++ " (name) VALUES (?)", .{}, .{input.name});
                input.id = app.db.getLastInsertRowID();
            }

            if (app.db.rowsAffected() == 1) {
                res.status = 201;
                try res.json(.{ .message = if (isUpdate) label ++ " updated" else label ++ " added", .data = input }, .{});
            } else {
                try jsonMessage(res, 400, if (isUpdate) "Failed to update " ++ label else "Failed to add " ++ label);
            }
        }
    }.route;
}

fn apiNotFound(_: *App, _: *httpz.Request, res: *httpz.Response) !void {
    try jsonMessage(res, 404, "Not found");
}

pub fn main() !void {
    // memory management
    const allocator = std.heap.smp_allocator;
    // var buffer: [1024 * 1024 * 10]u8 = undefined;
    // var fba = std.heap.FixedBufferAllocator.init(&buffer);
    // const allocator = fba.allocator();

    // init db, create table if not exists
    var database = try db.initDb();
    defer database.deinit();

    // start http server
    var app = App{
        .db = &database,
        .allocator = allocator,
        .mutex = std.Thread.Mutex{},
    };
    var server = try httpz.Server(*App).init(allocator, .{ .address = .localhost(3000) }, &app);
    defer server.deinit();
    var router = try server.router(.{});

    // Route for static files
    router.get("/*", serveStaticFile, .{});

    // api
    router.get("/api/applications", createDbRoute(Application, "SELECT * FROM " ++ applicationTableName ++ " ORDER BY applying_date DESC"), .{});
    router.get("/api/applications/last6months", createDbRoute(Application, "SELECT * FROM " ++ applicationTableName ++ " WHERE applying_date >= date('now', '-6 months') ORDER BY applying_date DESC"), .{});
    router.get("/api/statusTypes", createDbRoute(StatusType, "SELECT * FROM " ++ statusTypeTableName), .{});
    router.get("/api/contactTypes", createDbRoute(ContactType, "SELECT * FROM " ++ contactTypeTableName), .{});
    router.post("/api/application", upsertApplication, .{});
    router.put("/api/application", upsertApplication, .{});
    router.get("/api/application/:id", showApplication, .{});
    router.delete("/api/application/:id", deleteApplication, .{});
    const upsertStatusType = createTypeUpsertRoute(statusTypeTableName, "Status Type");
    router.post("/api/statusType", upsertStatusType, .{});
    router.put("/api/statusType", upsertStatusType, .{});
    const upsertContactType = createTypeUpsertRoute(contactTypeTableName, "Contact Type");
    router.post("/api/contactType", upsertContactType, .{});
    router.put("/api/contactType", upsertContactType, .{});
    router.all("/api/*", apiNotFound, .{});

    std.debug.print("Listening on localhost:3000\n", .{});
    try server.listen();
}

fn serveStaticFile(app: *App, req: *httpz.Request, res: *httpz.Response) !void {
    const allocator = app.allocator;
    const path = req.url.path;
    if (std.mem.eql(u8, path, "/") or std.fs.path.extension(path).len == 0) {
        try res.writer().writeAll(indexHtml);
        res.header("Content-Type", "text/html; charset=utf-8");
        return;
    } else if (std.mem.eql(u8, path, "/favicon.ico")) {
        try res.writer().writeAll(favicon);
        res.header("Content-Type", "image/x-icon");
        return;
    } else if (std.mem.eql(u8, path, "/app.css")) {
        try res.writer().writeAll(appCss);
        res.header("Content-Type", "text/css; charset=utf-8");
        return;
    } else if (std.mem.eql(u8, path, "/app.js")) {
        try res.writer().writeAll(appJs);
        res.header("Content-Type", "application/javascript");
        return;
    }
    const full_path = try std.fs.path.join(allocator, &.{ ".", path });
    defer allocator.free(full_path); // not needed for arena allocator

    var file = std.fs.cwd().openFile(full_path, .{}) catch {
        std.debug.print("File not found: {s}\n", .{full_path});
        res.status = 404;
        res.body = "Not found";
        return;
    };
    defer file.close();

    const buf = file.readToEndAlloc(allocator, 10 * 1024 * 1024) catch |err| { // max. 10MB
        std.debug.print("Error reading file: {s}, buffer to small\n", .{full_path});
        if (err == error.StreamTooLong) {
            res.status = 413;
            res.body = "File too large, exceeds 10MB limit";
            return;
        }
        return err;
    };
    defer allocator.free(buf); // not needed for arena allocator

    const file_extension = std.fs.path.extension(path);

    // Set the correct content type based on file extension
    if (std.mem.eql(u8, file_extension, ".html")) {
        res.header("Content-Type", "text/html; charset=utf-8");
    } else if (std.mem.eql(u8, file_extension, ".css")) {
        res.header("Content-Type", "text/css; charset=utf-8");
    } else if (std.mem.eql(u8, file_extension, ".ico")) {
        res.header("Content-Type", "image/x-icon");
    } else if (std.mem.eql(u8, file_extension, ".js")) {
        res.header("Content-Type", "application/javascript");
    } else {
        // For unknown file types, you can use a fallback or skip setting the header
        res.header("Content-Type", "application/octet-stream");
    }

    try res.writer().writeAll(buf);
}
