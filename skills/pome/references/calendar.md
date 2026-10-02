# Calendar decisions

Use `calendar_list_calendars` to resolve the destination and its source. An account/source and a calendar are different objects. A subscribed or shared calendar may be readable but unwritable; rely on returned writability rather than its name. Use the live catalog for source listing and calendar creation/rename/delete schemas.

## Time and availability

For event queries, use a bounded interval with explicit offset. Check every relevant calendar the user includes; a gap in one calendar alone is not overall availability. The availability tool compares the calendars supplied to it. It does not make a booking, consult attendees' private calendars, or reserve the resulting slot. Event `availability` can mark a supported event busy, free, tentative, or unavailable; preserve it unless the requested change concerns that status. A free event may be visible without blocking a free-time calculation.

For "tomorrow morning," derive tomorrow from the user's timezone, then preserve the user's definition of morning if established. A specific event needs a start and end or a duration that the user supplied or a known default. If duration remains material and unknown, ask before creating. For all-day events, respect the tool's exclusive end-date convention and report dates without inventing midnight notifications.

For travel, preserve each place's intended timezone. For recurring meetings, preserve local wall time with the recurrence timezone so a daylight-saving transition does not silently become a different meeting time. Verify the saved timezone and start/end fields.

For rules such as "the last weekday of each month," use the supported recurrence selectors rather than approximating with a fixed date. The live schema includes weekday ordinals and selectors for month days, months, year weeks/days, and set positions. Read their ranges and frequency constraints before combining them. Verify the saved rule; unsupported or provider-rejected combinations need a revised rule or the Calendar app.

## Editing

Fetch the current event and identify it using its returned ID and, when required, the occurrence date. Determine whether the request concerns one occurrence or future occurrences before writing. Do not infer that "move Friday's meeting" means change the entire series. The backend exposes the EventKit recurrence spans it supports; unsupported whole-series or exceptions require the Calendar app.

Patch only fields the user asked to change. Explicitly clearing alarms or recurrence is different from omitting those fields. Check the current schema for null and empty-array semantics. Retain location, URL, notes, and alarms during a time-only change.

Read representations contain more information than write inputs: `recurrence` returns an array of rules, while a write accepts one rule object or null. Omit empty selectors, read-only `first_day_of_week`, count=0, and null `until` when building a replacement rule. Alarm reads can include absolute/location details that the relative-alarm writer cannot reproduce. Leave these fields omitted on unrelated patches.

Read attendee/organizer fields for context where available. Existing events with an organizer or attendees cannot be edited, moved, or deleted; use the Calendar app for those changes. This integration does not provide attendee creation, RSVP changes, or a reliable invitation-sending workflow. Do not describe a local event save as sending an invitation. Use the app's supported invitation UI if the user's task needs it and that UI capability is available.

## User-facing result

Return the event title, local date/time and timezone, calendar/account, and verified change. If a conflict or permission failure prevents part of the request, state that action separately. Add the saved event ID when useful for a follow-up, without flooding the user with raw JSON.
