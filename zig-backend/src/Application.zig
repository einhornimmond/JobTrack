const std = @import("std");

pub const applicationTableName = "applications";
// empty dates are stored as '' and sent as null, like the TS backend does
pub const selectFrom = "SELECT id, applying_date, employer, webpage, position, contact_person, contact_person_gender, " ++
    "NULLIF(acknowledgement_date, '') AS acknowledgement_date, NULLIF(interview_date, '') AS interview_date, " ++
    "NULLIF(declination_date, '') AS declination_date, acknowledged_occured, interview_occured, declination_occured, " ++
    "contact_type_id, status_id FROM " ++ applicationTableName;

id: i32,
applying_date: []const u8,
employer: []const u8,
webpage: []const u8,
position: []const u8,
contact_person: []const u8,
contact_person_gender: []const u8,
acknowledgement_date: ?[]const u8,
interview_date: ?[]const u8,
declination_date: ?[]const u8,
acknowledged_occured: bool,
interview_occured: bool,
declination_occured: bool,
contact_type_id: i32,
status_id: i32,
