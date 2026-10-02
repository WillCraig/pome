# Reminders decisions

Resolve the destination list and its source using the current list results. A reminder list is represented as an EventKit calendar but remains distinct from an event calendar. Use a returned list ID, especially when names repeat between iCloud and other accounts.

## Dates, priority, and recurrence

A reminder can be undated, due on a date, or due at a time. "Buy milk" does not imply a due date. "By Friday" usually specifies a date; "remind me Friday at 9" specifies a time and timezone. Preserve date-only semantics rather than converting them into an arbitrary midnight UTC deadline. Use the live schema to represent those alternatives.

Keep priority values within the catalog's documented range. Do not translate a priority number into a different ordering without reading that convention. A due date and an alarm are separate fields; a stored due date is not evidence that macOS delivered a notification.

Use supported recurrence rules for repeating tasks. Inspect the saved recurrence and due date after creating or changing a rule. Apple may regenerate recurring reminders after completion; complete the identified instance and inspect current state before claiming that the series is finished. Do not implement recurrence by blindly making extra duplicate tasks.

Reads return an array of recurrence rules and alarm metadata; writes accept one recurrence object and relative alarms only. Build replacement rules from supported fields instead of copying the read result wholesale. Omit empty selector arrays, count=0, null until, and read-only first_day_of_week. Preserve unsupported absolute/location alarms by omitting alarms during unrelated edits.

## Completion and organization

Fetch the current reminder before marking it complete or reopening it. An already completed matching reminder is not an open duplicate to complete again. When a request identifies a task by title, search within the intended list and resolve duplicates with due date or notes.

For a move or batch organization task, list affected IDs and destinations in the working plan. Inspect current content and preserve notes, alarms, priority, URL, and recurrence unless a requested change affects them. Verify the final list ID and completion state after the write.

The public EventKit integration does not cover Reminders' tags, subtasks, sections, smart lists, assigned people, or native flagged-task controls. Do not substitute ordinary text for one of these controls while presenting it as the same feature. If a text convention would satisfy the user, say what convention you used.

## User-facing result

Report created, changed, completed, and skipped items separately when several were requested. State the list/account and the due date/time. Distinguish incomplete fetches or pagination from "no tasks found".
