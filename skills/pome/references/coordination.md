# Coordinating Calendar, Reminders, Notes, and Mail

These apps have independent writes. There is no cross-app transaction or automatic rollback.

## Meeting preparation and follow-through

Fetch the event, any specifically related note, and the relevant reminder list. Turn the user's requested action items into reminders and save a summary in the chosen note/folder. Put the event or note URL into another item only when the backend returns a usable URL; an opaque internal ID is not automatically a universal link.

Keep event commitments, tasks, and reference material distinct. A reminder due before a meeting does not occupy the calendar. A calendar block does not automatically complete a task. If the user requests both, create both and record the connection using supported URL/notes fields.

## Draft a meeting follow-up

Fetch the event with `calendar_get_event`. Copy attendee emails the payload already contains. Each attendee object has `name`, `url`, `is_current_user`, `status`, `role`, and `type`. The email is the address in a `mailto:` `url`. Pass that address to `mail_create_draft`, not the URL.

If any attendee has no email, stop before creating a draft. Do not search Contacts or another app for a replacement, and do not drop that attendee to draft to the rest. Do not add attendees. Do not edit, move, or delete an event that has an organizer or attendees.

Call `mail_create_draft` in `read-write`. Give that call its own `request_id`. Use a subject and a plain-text body. Omit `from` unless the user named a sender on an enabled Mail account. Do not call `mail_send_message`. The saved message stays unsent. This recipe does not use `full` mode.

## Planning a day or week

Read the bounded event interval and the relevant open tasks. Produce a plan from current data. Only turn it into calendar blocks or reminders if the user asked for those changes or has established ongoing authorization. Use writable iCloud destinations and check current conflicts before saving each block. A plan remains provisional until writes and readbacks succeed.

## Idempotency and partial failure

Give every independent mutation its own request ID. Keep the exact tool and arguments stable when retrying that operation. A retry with changed dates or destination is a different operation and needs a new ID after the earlier outcome is resolved.

Known safe preflight failures, such as missing permission, an unavailable helper, or a request rejected before any write, are retryable. Resolve that cause, then retry the same request ID and arguments. Do not interpret every error as preflight: a timeout or interrupted response can follow a successful write.

Record returned IDs as each operation succeeds. If step two fails after step one saved, report the saved item and unfinished step. Avoid starting the whole workflow over or automatically deleting an already useful result. A timeout or unknown outcome requires reconciliation before another create.

The operation journal's unknown-outcome protection cannot infer whether Apple completed a write. Retain the original key while fetching the named container and checking the expected fields and time, using the returned ID when available. If the change exists, continue with that discovered item. Only definitive absence or evidence of no effect permits a new logical action with a new key; do not clear the journal or invent a key to get past an unresolved reservation. If the result cannot be distinguished from an existing duplicate, leave the outcome explicit for the user instead of guessing.

## Repeated or scheduled work

The package does not schedule itself. Use the host agent's supported scheduler only when the user asks for recurring work. Specify timezone, destination IDs, read/write scope, retry policy, and behavior when the Mac is offline. Keep unchanged, non-actionable checks quiet unless the user requested periodic reports.

A cloud scheduler cannot make the Mac's native stores available while the Mac is offline. Resume by checking fresh source data and existing results; do not catch up by blindly replaying every missed write.
