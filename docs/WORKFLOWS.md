# Workflow examples

These prompts describe real intended work. The agent runs them with `"$HOME/.local/bin/pm"` on a connected, available Mac, with the relevant Apple permissions and the selected iCloud destinations. Replace bracketed names with your choices. The agent should resolve IDs before acting and fetch saved results afterward.

## Daily review

> Read today's events in my selected calendars and my open reminders due today or overdue. Use my timezone. Give me a short plan and flag conflicts. Do not change anything.

The agent queries a bounded event interval and relevant tasks. It must follow paging and report a partial fetch instead of implying the results cover every item. A plan does not reserve calendar time.

## Capture a task

> Add "Book bike service" to my iCloud [list] for Friday. Include "Ask about replacing the chain" in the notes. No specific notification time.

This creates a date-only reminder. "Friday" resolves using the conversation's current date and timezone. If several destination lists match, the agent resolves the account rather than choosing the first.

## Block focus time

> Find a free 90-minute window tomorrow between 9 AM and 5 PM across my [calendars]. Put "Finish Lab 24" in my iCloud [calendar] during the first suitable window, with a 10-minute alert.

The agent checks current availability across the specified calendars, creates one block, and verifies its time, timezone, destination, and alarm. Availability covers only the calendars provided; it does not reveal other people's schedules.

## Recurring reminder

> Remind me to back up my coursework every Sunday at 6 PM in my timezone, in my iCloud [list]. Start this Sunday and stop after December 20.

The agent uses a supported recurrence rule and checks the saved date/time, timezone, alarm, and recurrence. Reminder storage is separate from delivered notifications. If the requested recurrence cannot be represented, it should explain that boundary before substituting a different schedule.

## Draft a meeting follow-up

> Draft a follow-up for [meeting] to the people already invited. Save it as a draft. Do not send it.

The agent fetches the event with `calendar_get_event` and copies attendee emails already on that payload. An email is the address in an attendee's `mailto:` `url`, and that address is what goes in `to`. It calls `mail_create_draft` in `read-write` with its own `request_id`, a subject, and a plain-text body. If any attendee has no email, it stops and does not create the draft. It does not look up a replacement address, add attendees, or edit the invited event. It does not call `mail_send_message`.

## Meeting notes and tasks

> Append this meeting summary to my Notes note [title] in iCloud [folder]. Add the three action items below to Reminders [list], with the dates I gave. Keep the existing note content.

The agent fetches the note, checks that its body uses plain text or supported basic formatting, appends the summary, creates each action item with its own request ID, and verifies all saved objects. If the note contains a native checklist, table, attachment, or unrecognized rich markup, body edits are rejected; the agent can prepare a separate summary note when that satisfies your request. The apps have independent writes. If the note saved but one reminder failed, the report states that partial result and keeps the successful IDs for recovery.

## Change one calendar occurrence

> Move only next Tuesday's occurrence of [meeting] to 2 PM, keeping its duration and all other details.

The agent identifies the occurrence using current event data and applies the supported single-occurrence span. It verifies the saved occurrence. It does not change the series or claim invitations were sent.

## Organize notes

> Move the notes I created this week about Lab 24 from iCloud [inbox folder] to iCloud [coursework folder]. Show me the matching note titles first, then apply the move to those matches.

The requested preview is part of this workflow. The agent identifies account/folder and note IDs, then performs the approved moves without redoing title matching after each step. Moving a note between folders does not require editing its rich body.

## Export a note

> Export [note title] from iCloud [folder] as HTML and plain text into a local file so I can archive the written content.

The agent uses the export tool, writes the returned representations to files, and reports the paths. It labels the result as a text/HTML export. Attachment metadata and a rich note body are not a full-fidelity backup of the Notes document.

## Weekly recurring review

> Once the one-time weekly review works, schedule it for Fridays at 4 PM America/New_York. Read my upcoming week and open coursework reminders, append a dated review to [Notes note], and tell me only about conflicts, failures, or a decision you need. If my Mac is offline, report that the review is waiting for current Apple data; do not create catch-up duplicates.

The host agent's supported scheduler owns the schedule. This package executes individual tool calls and does not run a scheduler or install a background service.

## Recover after a timeout

> The reminder creation timed out. Keep the original request ID while checking whether the task already exists in the intended list. If it exists, use that item. Only after proving the earlier request had no effect may you create a new logical action with a new key. Report if the outcome cannot be determined.

An unknown outcome can follow a completed write. The operation journal and current container fetch help reconcile it; a new request ID must not be used merely to bypass unresolved duplicate protection. Known safe preflight errors are different: fix the permission/setup problem, then retry the same request ID and identical arguments. Do not clear a pending journal entry to force a retry.
