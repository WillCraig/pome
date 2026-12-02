# Mail live acceptance

Checks for Mail on a Mac. The unit tests use a fake AppleScript runner and synthetic messages. They do not open Mail, and they do not send mail. This list was not run on the machine that added it, and it is still the only live check. Do these steps yourself. Stop at the first failure. A passing unit test is not live acceptance.

Use a subject that starts with `pome-mail-acceptance-` plus a unique suffix. Do not read or change someone else's mail. Do not paste subjects, senders, or message text into an issue or a commit. The minimum path is the mode gates and the reads. The draft, send, and delete steps are optional and are marked that way.

## Before any Mail prompt

1. From this branch, run `./scripts/build.sh`. It ad-hoc signs `local.pome.cli`, runs `pm --self-test`, and replaces `"$HOME/.local/bin/pm"`. Replacing that binary can change the Calendar and Reminders identity macOS already granted. If those grants matter, record `codesign -dv --verbose=2 "$HOME/.local/bin/pm"` before the build.
2. Use a temporary journal. Do not point it at `~/Library/Application Support/pome`.

```sh
export POME_STATE_DIR="$(mktemp -d /tmp/pome-mail.XXXXXX)"
"$HOME/.local/bin/pm" doctor
```

3. `doctor` must exit 0 and must not show a Mail or Notes prompt. It must not print a subject or a message body. In the JSON, `mail_automation` is `not_tested`, `mail_script_present` is true, `notes_automation` is `not_tested`, `icloud_sync_verified` is false, and `tool_count` is 53.
4. `"$HOME/.local/bin/pm" tools` lists these eight names and no other `mail_*` tool: `mail_list_accounts`, `mail_list_mailboxes`, `mail_list_messages`, `mail_get_message`, `mail_move_message`, `mail_create_draft`, `mail_send_message`, `mail_delete_message`.

## Mode gates, still with no Mail prompt

These ids are fake. The commands return before Mail.

```sh
"$HOME/.local/bin/pm" --mode read-only call mail_create_draft --json '{"subject":"pome-mail-acceptance-mode"}'
"$HOME/.local/bin/pm" --mode read-only call mail_send_message --json '{"subject":"pome-mail-acceptance-mode","to":["synthetic@example.com"]}'
"$HOME/.local/bin/pm" --mode read-write call mail_send_message --json '{"subject":"pome-mail-acceptance-mode","to":["synthetic@example.com"],"dry_run":true}'
"$HOME/.local/bin/pm" --mode read-write call mail_delete_message --json '{"message_id":"not-a-real-id"}'
"$HOME/.local/bin/pm" --mode read-write call mail_move_message --json '{"message_id":"not-a-real-id","mailbox_id":"not-a-real-box","dry_run":true}'
"$HOME/.local/bin/pm" call pome_request_access --json '{"domain":"mail"}'
```

Expect `read_only`, then `send_disabled`, then `send_disabled` again (a send preview still needs `full`), then `delete_disabled`, then `ok: true` with `dry_run: true`, then `invalid_argument`. None of these may open Mail or create `POME_STATE_DIR/requests.sqlite3`. There is no Mail domain on `request-access`.

A send preview in full mode also must not open Mail:

```sh
"$HOME/.local/bin/pm" --mode full call mail_send_message --json '{"subject":"pome-mail-acceptance-preview","to":["synthetic@example.com"],"dry_run":true,"request_id":"pome-mail-acceptance-preview"}'
```

Expect `dry_run: true`. Count the messages in Drafts and Sent before and after. Both counts stay the same.

## The step that may prompt

Run this in a terminal you can see, and only when you are ready to answer the dialog:

```sh
"$HOME/.local/bin/pm" call mail_list_accounts --json '{}'
```

The Automation dialog is for controlling Mail. Its usage text is the single `NSAppleEventsUsageDescription` in `native/Info.plist`, which also covers Notes:

> Let Pome manage Apple Notes and Mail through those apps on this Mac. Mail access is used to find, read, and file messages, to save drafts, and to send a message or move one to Trash only when you ask in full mode.

If you deny it, the command returns `AUTOMATION_DENIED` and this list stops. If you allow it, the JSON is `{ok:true,data:{accounts:[...]}}`. Each account has `id`, `name`, `enabled`, and `email_addresses`. It must not include a password, user name, server name, or port.

Then:

```sh
"$HOME/.local/bin/pm" call mail_list_mailboxes --json '{}'
"$HOME/.local/bin/pm" call mail_list_messages --json '{"mailbox_id":"MAILBOX_ID","limit":1,"include_body":false}'
```

Use a `mailbox_id` from the mailbox list. The message page has one message at most, `include_body` was false so there is no `content`, and the messages are in Mail's order. If `scan_limited` is true, `has_more` is null and the result includes `resume_examined`. That is not the end of the mailbox. A later call can pass that `resume_examined` to continue.

```sh
"$HOME/.local/bin/pm" call mail_get_message --json '{"message_id":"MESSAGE_ID"}'
```

The result has plain `content`, `rfc822_message_id` when Mail has one, `bcc`, and attachment metadata (`name`, `mime_type`, `file_size`, `downloaded`). It has no raw source and no attachment bytes. If the message was unread, `read_status_restored` is true only when Pome saw it unread again after the restore attempt. Look at that message in Mail and confirm the unread state matches what you expect. A timeout, or another client reading the same message, can leave it marked read. That flag is not proof about other devices.

A mailbox id that is not in the list, and a message id you invent, must be `NOT_FOUND` or `INVALID_ARGUMENT`. Neither call may move or send mail.

```sh
"$HOME/.local/bin/pm" call mail_get_message --json '{"message_id":"m~not-a-real-message"}'
```

## Optional move

File one message you created between two mailboxes that are not Trash. Read-write is enough.

```sh
"$HOME/.local/bin/pm" --mode read-write call mail_move_message --json '{"message_id":"MESSAGE_ID","mailbox_id":"OTHER_MAILBOX_ID","request_id":"pome-mail-acceptance-move-UNIQUE"}'
```

Expect `moved: true` and `sent: false`. The message is in the destination mailbox. Repeat the same command with the same `request_id` and the same ids. The second result has `replayed: true` and Mail does not file a second copy. If Mail cannot identify the account Trash mailbox, this read-write move is refused and the message stays put. That refusal is fail-closed, not a successful file.

Then try to file a message into the mailbox whose `is_trash` is true, still in read-write mode. That call is `UNSUPPORTED_OPERATION` and the message stays where it was. The same destination in `--mode full` is allowed and lands in Trash. Do not empty Trash.

## Optional journal check

After the draft or send below, if you passed `request_id`, open `$POME_STATE_DIR/requests.sqlite3` and confirm the stored result has the subject and does not contain the body text. Do not paste the row into an issue.

## Optional draft

Only if you want a draft left in Mail. This does not call send. Mail may autosave it into Drafts several seconds later, so wait about 30 seconds and then look.

```sh
"$HOME/.local/bin/pm" --mode read-write call mail_create_draft --json '{"subject":"pome-mail-acceptance-UNIQUE","body":"Synthetic draft. Do not send.","request_id":"pome-mail-acceptance-draft-UNIQUE"}'
```

Expect `sent: false`, `accepted: false`, `remote_delivery_confirmed: false`, and `message_id` null. The result echoes the subject and not the body. The subject appears in Drafts and not in Sent. Do not delete other drafts by subject. Leave this draft, or delete only this one by hand in Mail.

## Optional send

Only to an address you control, and only when you mean to send. `full` is required.

```sh
"$HOME/.local/bin/pm" --mode full call mail_send_message --json '{"subject":"pome-mail-acceptance-send-UNIQUE","body":"Synthetic send from Pome acceptance.","to":["YOUR_OWN_ADDRESS"],"request_id":"pome-mail-acceptance-send-UNIQUE"}'
```

`accepted: true` means Mail accepted the send. `remote_delivery_confirmed` stays false. A copy may remain in Drafts. Do not treat the JSON as proof the remote server delivered it. Do not delete other messages by subject.

## Optional delete

Move a message you created, not a message you need. `full` is required.

```sh
"$HOME/.local/bin/pm" --mode full call mail_delete_message --json '{"message_id":"MESSAGE_ID","request_id":"pome-mail-acceptance-delete-UNIQUE"}'
```

Expect `deleted: true`, `trashed: true`, `permanent: false`, and `sent: false`. The message is in the account Trash mailbox, including when that mailbox has a custom or localized name. Call the tool again with the Trash copy's id. That second call is `UNSUPPORTED_OPERATION`. Pome does not permanently delete mail. If the first call says Mail could not identify Trash, the message must still be in the original mailbox. Do not retry it with another tool.

## Do not test these here

Rules, VIP, plugins, smart mailboxes, passwords, server settings, forwarding, reply, redirect, attachment download, and `save`. The catalog does not expose them. A unit test failure on this list is a product bug. A missing Automation grant is a permission choice, not a catalog bug.
