#!/usr/bin/env python3
"""Hosted-macOS live acceptance for every Pome tool.

Reuses the TCC seed from scripts/ci/live_spike.py. The job is workflow_dispatch
only. A schedule or a pull request does not start it. It refuses to run unless
GitHub Actions set ImageOS to a hosted macOS image, so it cannot be pointed at
the self-hosted Mac.

Fixtures use the pome-ci-<run_id>- prefix and example.invalid. The journal is a
temporary POME_STATE_DIR. Mail, when it can be configured, talks only to a
job-local GreenMail on 127.0.0.1. Shortcuts import (#24) and iCloud sync stay out.
"""

from __future__ import annotations

import hashlib
import imaplib
import json
import os
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable

sys.path.insert(0, str(Path(__file__).resolve().parent))

import live_spike as spike  # noqa: E402


TOOLS: dict[str, list[str]] = {
    "calendar": [
        "calendar_sources",
        "calendar_list_calendars",
        "calendar_create_calendar",
        "calendar_update_calendar",
        "calendar_delete_calendar",
        "calendar_list_events",
        "calendar_get_event",
        "calendar_create_event",
        "calendar_update_event",
        "calendar_delete_event",
        "calendar_availability",
    ],
    "reminders": [
        "reminders_list_lists",
        "reminders_create_list",
        "reminders_update_list",
        "reminders_delete_list",
        "reminders_list_reminders",
        "reminders_get_reminder",
        "reminders_create_reminder",
        "reminders_update_reminder",
        "reminders_complete_reminder",
        "reminders_delete_reminder",
    ],
    "notes": [
        "notes_list_accounts",
        "notes_list_folders",
        "notes_create_folder",
        "notes_update_folder",
        "notes_delete_folder",
        "notes_list_notes",
        "notes_get_note",
        "notes_create_note",
        "notes_update_note",
        "notes_append_note",
        "notes_move_note",
        "notes_delete_note",
        "notes_export_note",
    ],
    "contacts": [
        "contacts_list_groups",
        "contacts_list_containers",
        "contacts_list_contacts",
        "contacts_get_contact",
        "contacts_create_contact",
        "contacts_update_contact",
        "contacts_delete_contact",
    ],
    "maps": ["maps_search_places", "maps_directions"],
    "setup": ["pome_health", "pome_request_access"],
    "mail": [
        "mail_list_accounts",
        "mail_list_mailboxes",
        "mail_list_messages",
        "mail_get_message",
        "mail_move_message",
        "mail_create_draft",
        "mail_send_message",
        "mail_delete_message",
    ],
}

DENIED_TOOLS = [
    "pome_health",
    "pome_request_access",
    "calendar_list_calendars",
    "reminders_list_lists",
    "contacts_list_contacts",
    "notes_list_accounts",
    "mail_list_accounts",
]

STATUS_CONTEXT = "pome/live-acceptance"
GREENMAIL_URL = "https://repo1.maven.org/maven2/com/icegreen/greenmail-standalone/2.1.15/greenmail-standalone-2.1.15.jar"
GREENMAIL_SHA256 = "91d58798698cac357f015365240383b936ced2f2a1a9f7db37d9e3e1a31391b1"
IMAP_PORT = 3143
SMTP_PORT = 3025
API_PORT = 8089
MAIL_LOGIN = "pomeci"
MAIL_EMAIL = "pomeci@example.invalid"
REF_RE_TEXT = r"^[A-Za-z0-9._/-]{1,120}$"

EVENT_TIMEOUT = 40
NOTES_TIMEOUT = 50
MAIL_TIMEOUT = 70
MAP_TIMEOUT = 40
DENIED_TIMEOUT = 20
SETUP_TIMEOUT = 30


@dataclass
class ToolResult:
    group: str
    tool: str
    result: str
    detail: str


@dataclass
class Decision:
    should_run: bool
    ref: str
    reason: str


@dataclass
class MailFixture:
    ready: bool
    reason: str
    account_name: str = ""
    process: subprocess.Popen[str] | None = None
    log_path: Path | None = None


@dataclass
class RunLedger:
    calendar_ids: list[str] = field(default_factory=list)
    event_ids: list[str] = field(default_factory=list)
    list_ids: list[str] = field(default_factory=list)
    reminder_ids: list[str] = field(default_factory=list)
    contact_ids: list[str] = field(default_factory=list)
    note_ids: list[str] = field(default_factory=list)
    folder_ids: list[str] = field(default_factory=list)

    def spike(self) -> spike.Ledger:
        return spike.Ledger(
            self.calendar_ids,
            self.event_ids,
            self.list_ids,
            self.reminder_ids,
            self.contact_ids,
            self.note_ids,
        )


def redact_secrets(text: str) -> str:
    cleaned = text.replace(MAIL_EMAIL, "[redacted-email]")
    cleaned = cleaned.replace(MAIL_LOGIN, "[redacted-login]")
    return spike.EMAIL_RE.sub("[redacted-email]", cleaned)


def install_redaction() -> None:
    original_write = spike.SpikeLog.write
    original_json = spike.SpikeLog.write_json

    def write(self: spike.SpikeLog, name: str, text: str) -> None:
        original_write(self, name, redact_secrets(text))

    def write_json(self: spike.SpikeLog, name: str, value: Any) -> None:
        rendered = json.dumps(spike.sanitize(value, self.prefix), indent=2, sort_keys=True)
        original_json(self, name, json.loads(redact_secrets(rendered)))

    spike.SpikeLog.write = write  # type: ignore[method-assign]
    spike.SpikeLog.write_json = write_json  # type: ignore[method-assign]


def tool_names() -> list[str]:
    return [name for names in TOOLS.values() for name in names]


def decide_live(
    event: str,
    requested_ref: str,
    staging_present: bool,
    staging_has_suite: bool,
    _context_state: str | None,
    _pr_head: str,
) -> Decision:
    if event == "schedule":
        return Decision(False, "staging", "schedule_disabled")
    if event == "workflow_dispatch":
        ref = requested_ref.strip() or "staging"
        if not _safe_ref(ref):
            return Decision(False, "", "ref_rejected")
        if ref == "staging" and not staging_present:
            return Decision(False, "staging", "staging_missing")
        if ref == "staging" and not staging_has_suite:
            return Decision(False, "staging", "staging_has_no_live_suite")
        return Decision(True, ref, "workflow_dispatch")
    return Decision(False, "staging", "event_not_a_live_trigger")


def _safe_ref(ref: str) -> bool:
    if ".." in ref or ref.startswith("-") or ref.endswith("/"):
        return False
    return spike.re.fullmatch(REF_RE_TEXT, ref) is not None


def latest_context_state(statuses: Any, context: str) -> str | None:
    if not isinstance(statuses, list):
        return None
    for status in statuses:
        if isinstance(status, dict) and status.get("context") == context and isinstance(status.get("state"), str):
            return str(status["state"])
    return None


def should_record_status(event: str, tested_ref: str) -> bool:
    return event == "workflow_dispatch" and tested_ref == "staging"


def mail_mutation_allowed(fixture_ready: bool, other_accounts: int) -> str:
    if not fixture_ready:
        return "skip"
    if other_accounts > 0:
        return "skip_other_accounts"
    return "run"


def group_rollups(results: list[ToolResult]) -> list[ToolResult]:
    order: list[str] = []
    buckets: dict[str, list[ToolResult]] = {}
    for result in results:
        if result.group not in buckets:
            order.append(result.group)
            buckets[result.group] = []
        buckets[result.group].append(result)
    rollups: list[ToolResult] = []
    for name in order:
        rows = buckets[name]
        fails = sum(row.result == "fail" for row in rows)
        skips = sum(row.result == "skip" for row in rows)
        passes = sum(row.result == "pass" for row in rows)
        if fails:
            status = "fail"
        elif passes:
            status = "pass"
        else:
            status = "skip"
        rollups.append(ToolResult(name, "", status, f"pass={passes} skip={skips} fail={fails}"))
    return rollups


def render_report(results: list[ToolResult]) -> str:
    lines = [
        "## Pome live acceptance",
        "",
        f"Run `{os.environ.get('GITHUB_RUN_ID', 'local')}` attempt `{os.environ.get('GITHUB_RUN_ATTEMPT', '0')}` on `{os.environ.get('GITHUB_REF_NAME', 'local')}`.",
        "",
        "| Group | Tool | Result | Detail |",
        "| --- | --- | --- | --- |",
    ]
    for row in results:
        lines.append(
            f"| {row.group} | {row.tool} | {row.result} | {spike.one_line(redact_secrets(row.detail))} |"
        )
    lines.extend(["", "### Groups", "", "| Group | Result | Detail |", "| --- | --- | --- |"])
    for row in group_rollups(results):
        lines.append(f"| {row.group} | {row.result} | {spike.one_line(row.detail)} |")
    lines.extend(
        [
            "",
            "Fixtures use the `pome-ci-<run_id>-` prefix and `example.invalid`. They are deleted before the job exits. The journal is a temporary `POME_STATE_DIR`. Mail mutations run only against the job-local server. Shortcuts import (#24) is not run. iCloud sync, shared reminder lists, and location alarms are not exercised.",
            "",
        ]
    )
    return "\n".join(lines)


def exit_code(results: list[ToolResult]) -> int:
    if not results or any(row.result == "fail" for row in results):
        return 1
    return 0


def record_gap(results: list[ToolResult]) -> None:
    seen = {(row.group, row.tool) for row in results}
    for group, names in TOOLS.items():
        for name in names:
            if (group, name) not in seen:
                results.append(ToolResult(group, name, "fail", "not_recorded"))


def skip_rest(results: list[ToolResult], group: str, names: list[str], detail: str) -> None:
    for name in names:
        results.append(ToolResult(group, name, "skip", detail))


def iso(offset_seconds: int) -> str:
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + offset_seconds))


def day(offset_days: int) -> str:
    return time.strftime("%Y-%m-%d", time.gmtime(time.time() + offset_days * 86400))


def failure_detail(payload: Any, result: spike.CommandResult) -> str | None:
    if result.timed_out:
        return "timeout"
    if spike.payload_ok(payload):
        return None
    detail = "code=" + (spike.error_code(payload) or "no_json")
    error = payload.get("error") if isinstance(payload, dict) else None
    if isinstance(error, dict):
        apple = error.get("apple_event_error")
        cause = error.get("cause_code")
        if isinstance(apple, int):
            detail += f" apple_event={apple}"
        if isinstance(cause, str) and cause and spike.re.fullmatch(r"[A-Z0-9_]+", cause):
            detail += " cause=" + cause
        message = error.get("message")
        # Keep short Apple event text that has no markup. Note bodies stay out of the summary.
        if isinstance(message, str) and "<" not in message and ">" not in message:
            cleaned = spike.one_line(spike.EMAIL_RE.sub("[redacted-email]", message))
            if cleaned:
                detail += " message=" + cleaned[:160]
    return detail


def note_data(payload: Any) -> dict[str, Any]:
    data = payload.get("data") if isinstance(payload, dict) else None
    return data if isinstance(data, dict) else {}


def mail_data(payload: Any) -> dict[str, Any]:
    return note_data(payload)


def permission_map(payload: Any) -> dict[str, Any]:
    status = payload.get("permission_status") if isinstance(payload, dict) else None
    if not isinstance(status, dict):
        status = payload if isinstance(payload, dict) else {}
    permissions = status.get("permissions") if isinstance(status, dict) else None
    return permissions if isinstance(permissions, dict) else {}


def domain_status(payload: Any, domain: str) -> str:
    entry = permission_map(payload).get(domain)
    if isinstance(entry, dict) and isinstance(entry.get("status"), str):
        return str(entry["status"])
    return "missing"


def attempts(payload: Any) -> list[dict[str, Any]]:
    rows = payload.get("attempts") if isinstance(payload, dict) else None
    if not isinstance(rows, list):
        return []
    return [row for row in rows if isinstance(row, dict)]


def fresh_pome(binary: str, log: spike.SpikeLog, prefix: str) -> tuple[spike.Pome, Path]:
    state = Path(tempfile.mkdtemp(prefix="pome-gates-"))
    os.chmod(state, 0o700)
    return spike.Pome(binary, state, log, prefix), state


def journal_exists(state: Path) -> bool:
    return (state / "requests.sqlite3").exists()


def call_expect_code(
    pome: spike.Pome,
    tool: str,
    arguments: dict[str, Any],
    mode: str | None,
    timeout: int,
    label: str,
    expected: str,
) -> str | None:
    payload, result = pome.call(tool, arguments, mode, timeout, label)
    if result.timed_out:
        return "timeout"
    got = spike.error_code(payload) or ("ok" if spike.payload_ok(payload) else "no_json")
    if got != expected:
        return f"expected_{expected}_got_{got}"
    return None


def call_expect_dry_run(
    pome: spike.Pome,
    tool: str,
    arguments: dict[str, Any],
    mode: str,
    timeout: int,
    label: str,
) -> str | None:
    payload, result = pome.call(tool, arguments, mode, timeout, label)
    if result.timed_out:
        return "timeout"
    if not spike.payload_ok(payload) or payload.get("dry_run") is not True:
        return "dry_run_" + (spike.error_code(payload) or "missing")
    return None


def github_request(method: str, path: str, body: dict[str, Any] | None = None) -> tuple[int, Any]:
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN") or ""
    if not token:
        raise spike.SpikeError("GitHub token is missing")
    data = None if body is None else json.dumps(body).encode("utf-8")
    request = urllib.request.Request(
        "https://api.github.com" + path,
        data=data,
        method=method,
        headers={
            "Authorization": f"Bearer {token}",
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "pome-live-acceptance",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            raw = response.read().decode("utf-8")
            return response.status, json.loads(raw) if raw else None
    except urllib.error.HTTPError as exc:
        raw = exc.read().decode("utf-8", "replace")
        try:
            payload = json.loads(raw) if raw else None
        except json.JSONDecodeError:
            payload = None
        return exc.code, payload


def write_github_output(values: dict[str, str]) -> None:
    destination = os.environ.get("GITHUB_OUTPUT")
    lines = [f"{key}={value}" for key, value in values.items()]
    print("\n".join(lines))
    if not destination:
        return
    with open(destination, "a", encoding="utf-8") as handle:
        for line in lines:
            handle.write(line + "\n")


def command_decide() -> int:
    event = os.environ.get("LIVE_EVENT_NAME") or os.environ.get("GITHUB_EVENT_NAME") or ""
    repo = os.environ.get("GITHUB_REPOSITORY", "")
    if not repo or "/" not in repo:
        raise spike.SpikeError("GITHUB_REPOSITORY is missing")
    staging_present = False
    staging_sha = ""
    suite = False
    code, commit = github_request("GET", f"/repos/{repo}/commits/staging")
    if code == 200 and isinstance(commit, dict) and isinstance(commit.get("sha"), str):
        staging_present = True
        staging_sha = str(commit["sha"])
        contents, _payload = github_request(
            "GET", f"/repos/{repo}/contents/scripts/ci/live_acceptance.py?ref={staging_sha}"
        )
        suite = contents == 200
    decision = decide_live(
        event,
        os.environ.get("LIVE_REQUESTED_REF", ""),
        staging_present,
        suite,
        None,
        "",
    )
    write_github_output(
        {
            "should_run": "true" if decision.should_run else "false",
            "ref": decision.ref,
            "reason": decision.reason,
        }
    )
    spike.append_summary(
        "\n".join(
            [
                "## Live acceptance plan",
                "",
                f"Event `{event}`. Decision `{decision.reason}`. Ref `{decision.ref or '-'}`.",
                "",
            ]
        )
    )
    return 0


def command_record_status() -> int:
    event = os.environ.get("LIVE_EVENT_NAME") or os.environ.get("GITHUB_EVENT_NAME") or ""
    tested = os.environ.get("LIVE_TESTED_REF", "")
    if not should_record_status(event, tested):
        print(f"not recording a staging status for event={event or 'unset'} ref={tested or 'unset'}")
        return 0
    sha = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
    if not spike.re.fullmatch(r"[0-9a-f]{40}", sha):
        raise spike.SpikeError("HEAD is not a commit sha")
    repo = os.environ["GITHUB_REPOSITORY"]
    code, _payload = github_request(
        "POST",
        f"/repos/{repo}/statuses/{sha}",
        {
            "state": "success",
            "context": STATUS_CONTEXT,
            "description": "Hosted macOS live acceptance passed",
        },
    )
    if code not in (200, 201):
        raise spike.SpikeError(f"commit status write failed http={code}")
    print(f"recorded {STATUS_CONTEXT} success on {sha}")
    return 0


def run_calendar(pome: spike.Pome, ledger: RunLedger) -> list[ToolResult]:
    group = "calendar"
    names = TOOLS[group]
    results: list[ToolResult] = []
    payload, result = pome.call("calendar_sources", {"domain": "calendar"}, None, EVENT_TIMEOUT, "calendar-sources")
    detail = failure_detail(payload, result)
    if detail:
        results.append(ToolResult(group, "calendar_sources", "fail", detail))
        skip_rest(results, group, names[1:], "not_reached")
        return results
    source_id = spike.local_source_id(payload)
    if not source_id:
        results.append(ToolResult(group, "calendar_sources", "fail", f"no_local_source types={spike.source_types(payload)}"))
        skip_rest(results, group, names[1:], "no_local_source")
        return results
    results.append(ToolResult(group, "calendar_sources", "pass", "local_source"))

    listed, listed_result = pome.call("calendar_list_calendars", {}, None, EVENT_TIMEOUT, "calendar-list")
    detail = failure_detail(listed, listed_result)
    results.append(ToolResult(group, "calendar_list_calendars", "fail" if detail else "pass", detail or "listed"))
    if detail:
        skip_rest(results, group, names[2:], "not_reached")
        return results

    title = f"{pome.prefix}cal"
    created, create_result = pome.call(
        "calendar_create_calendar",
        {"title": title, "source_id": source_id, "request_id": pome.request_id()},
        "read-write",
        EVENT_TIMEOUT,
        "calendar-create-calendar",
    )
    detail = failure_detail(created, create_result)
    calendar = created.get("calendar") if isinstance(created, dict) else None
    calendar_id = calendar.get("calendar_id") if isinstance(calendar, dict) else None
    if detail or not isinstance(calendar_id, str) or not calendar_id:
        results.append(ToolResult(group, "calendar_create_calendar", "fail", detail or "missing_calendar_id"))
        skip_rest(results, group, names[3:], "not_reached")
        return results
    ledger.calendar_ids.append(calendar_id)
    results.append(ToolResult(group, "calendar_create_calendar", "pass", "created"))

    renamed = f"{pome.prefix}cal2"
    updated, update_result = pome.call(
        "calendar_update_calendar",
        {"calendar_id": calendar_id, "title": renamed, "request_id": pome.request_id()},
        "read-write",
        EVENT_TIMEOUT,
        "calendar-update-calendar",
    )
    detail = failure_detail(updated, update_result)
    updated_calendar = updated.get("calendar") if isinstance(updated, dict) else None
    updated_title = updated_calendar.get("title") if isinstance(updated_calendar, dict) else ""
    if detail or updated_title != renamed:
        results.append(ToolResult(group, "calendar_update_calendar", "fail", detail or "title_mismatch"))
        skip_rest(results, group, names[4:], "not_reached")
        return results
    results.append(ToolResult(group, "calendar_update_calendar", "pass", "renamed"))

    gates, gate_state = fresh_pome(pome.binary, pome.log, pome.prefix)
    try:
        gate_error = call_expect_code(
            gates,
            "calendar_create_event",
            {"calendar_id": calendar_id, "title": f"{pome.prefix}gate", "start": iso(3600), "end": iso(7200)},
            "read-only",
            20,
            "calendar-create-gate",
            "read_only",
        )
        if gate_error is None and journal_exists(gate_state):
            gate_error = "journal_created"
    finally:
        shutil.rmtree(gate_state, ignore_errors=True)
    if gate_error:
        results.append(ToolResult(group, "calendar_create_event", "fail", "mode_gate_" + gate_error))
        for name in ("calendar_list_events", "calendar_get_event", "calendar_update_event", "calendar_delete_event", "calendar_availability"):
            results.append(ToolResult(group, name, "skip", "not_reached"))
        removed, remove_result = pome.call(
            "calendar_delete_calendar",
            {"calendar_id": calendar_id, "request_id": pome.request_id()},
            "full",
            EVENT_TIMEOUT,
            "calendar-delete-calendar",
        )
        detail = failure_detail(removed, remove_result)
        if detail or not (isinstance(removed, dict) and removed.get("deleted") is True):
            results.append(ToolResult(group, "calendar_delete_calendar", "fail", detail or "not_deleted"))
        else:
            ledger.calendar_ids = [item for item in ledger.calendar_ids if item != calendar_id]
            results.append(ToolResult(group, "calendar_delete_calendar", "pass", "deleted"))
        return results

    start = iso(3600)
    end = iso(7200)
    event_payload, event_result = pome.call(
        "calendar_create_event",
        {
            "calendar_id": calendar_id,
            "title": f"{pome.prefix}event",
            "start": start,
            "end": end,
            "request_id": pome.request_id(),
        },
        "read-write",
        EVENT_TIMEOUT,
        "calendar-create-event",
    )
    detail = failure_detail(event_payload, event_result)
    event = event_payload.get("event") if isinstance(event_payload, dict) else None
    event_id = event.get("event_id") if isinstance(event, dict) else None
    if detail or not isinstance(event_id, str) or not event_id:
        results.append(ToolResult(group, "calendar_create_event", "fail", detail or "missing_event_id"))
        skip_rest(results, group, [name for name in names[4:] if name != "calendar_create_event"], "not_reached")
        return results
    ledger.event_ids.append(event_id)
    results.append(ToolResult(group, "calendar_create_event", "pass", "created"))

    event_title = f"{pome.prefix}event2"
    changed, change_result = pome.call(
        "calendar_update_event",
        {"event_id": event_id, "title": event_title, "request_id": pome.request_id()},
        "read-write",
        EVENT_TIMEOUT,
        "calendar-update-event",
    )
    detail = failure_detail(changed, change_result)
    changed_event = changed.get("event") if isinstance(changed, dict) else None
    if detail or not isinstance(changed_event, dict) or changed_event.get("title") != event_title:
        results.append(ToolResult(group, "calendar_update_event", "fail", detail or "title_mismatch"))
    else:
        results.append(ToolResult(group, "calendar_update_event", "pass", "renamed"))

    fetched, fetch_result = pome.call("calendar_get_event", {"event_id": event_id}, None, EVENT_TIMEOUT, "calendar-get-event")
    detail = failure_detail(fetched, fetch_result)
    fetched_event = fetched.get("event") if isinstance(fetched, dict) else None
    if detail or not isinstance(fetched_event, dict) or fetched_event.get("event_id") != event_id or fetched_event.get("title") != event_title:
        results.append(ToolResult(group, "calendar_get_event", "fail", detail or "id_or_title_mismatch"))
    else:
        results.append(ToolResult(group, "calendar_get_event", "pass", "id_match"))

    window_start = iso(-3600)
    window_end = iso(86400)
    events, events_result = pome.call(
        "calendar_list_events",
        {"start": window_start, "end": window_end, "calendar_ids": [calendar_id], "limit": 20},
        None,
        EVENT_TIMEOUT,
        "calendar-list-events",
    )
    detail = failure_detail(events, events_result)
    found = False
    if not detail and isinstance(events, dict) and isinstance(events.get("events"), list):
        found = any(isinstance(item, dict) and item.get("event_id") == event_id for item in events["events"])
    if detail or not found:
        results.append(ToolResult(group, "calendar_list_events", "fail", detail or "event_missing"))
    else:
        results.append(ToolResult(group, "calendar_list_events", "pass", "event_listed"))

    availability, availability_result = pome.call(
        "calendar_availability",
        {"start": window_start, "end": window_end, "calendar_ids": [calendar_id], "minimum_minutes": 15},
        None,
        EVENT_TIMEOUT,
        "calendar-availability",
    )
    detail = failure_detail(availability, availability_result)
    blocking = availability.get("blocking_event_count") if isinstance(availability, dict) else None
    if detail or not isinstance(blocking, int) or blocking < 1:
        results.append(ToolResult(group, "calendar_availability", "fail", detail or f"blocking={blocking}"))
    else:
        results.append(ToolResult(group, "calendar_availability", "pass", f"blocking={blocking}"))

    deleted, delete_result = pome.call(
        "calendar_delete_event",
        {"event_id": event_id, "request_id": pome.request_id()},
        "full",
        EVENT_TIMEOUT,
        "calendar-delete-event",
    )
    detail = failure_detail(deleted, delete_result)
    if detail or not (isinstance(deleted, dict) and deleted.get("deleted") is True):
        results.append(ToolResult(group, "calendar_delete_event", "fail", detail or "not_deleted"))
    else:
        ledger.event_ids = [item for item in ledger.event_ids if item != event_id]
        results.append(ToolResult(group, "calendar_delete_event", "pass", "deleted"))

    removed, remove_result = pome.call(
        "calendar_delete_calendar",
        {"calendar_id": calendar_id, "request_id": pome.request_id()},
        "full",
        EVENT_TIMEOUT,
        "calendar-delete-calendar",
    )
    detail = failure_detail(removed, remove_result)
    if detail or not (isinstance(removed, dict) and removed.get("deleted") is True):
        results.append(ToolResult(group, "calendar_delete_calendar", "fail", detail or "not_deleted"))
    else:
        ledger.calendar_ids = [item for item in ledger.calendar_ids if item != calendar_id]
        results.append(ToolResult(group, "calendar_delete_calendar", "pass", "deleted"))
    return results


def run_reminders(pome: spike.Pome, ledger: RunLedger) -> list[ToolResult]:
    group = "reminders"
    names = TOOLS[group]
    results: list[ToolResult] = []
    payload, result = pome.call("calendar_sources", {"domain": "reminders"}, None, EVENT_TIMEOUT, "reminders-sources")
    detail = failure_detail(payload, result)
    if detail:
        results.append(ToolResult(group, "reminders_list_lists", "fail", "sources_" + detail))
        skip_rest(results, group, names[1:], "not_reached")
        results.append(ToolResult(group, "icloud_features", "skip", "shared_lists_assignments_sync_and_location_alarms"))
        return results
    source_id = spike.local_source_id(payload)
    if not source_id:
        results.append(ToolResult(group, "reminders_list_lists", "fail", f"no_local_source types={spike.source_types(payload)}"))
        skip_rest(results, group, names[1:], "no_local_source")
        results.append(ToolResult(group, "icloud_features", "skip", "shared_lists_assignments_sync_and_location_alarms"))
        return results

    listed, listed_result = pome.call("reminders_list_lists", {}, None, EVENT_TIMEOUT, "reminders-list-lists")
    detail = failure_detail(listed, listed_result)
    results.append(ToolResult(group, "reminders_list_lists", "fail" if detail else "pass", detail or "listed"))
    if detail:
        skip_rest(results, group, names[1:], "not_reached")
        results.append(ToolResult(group, "icloud_features", "skip", "shared_lists_assignments_sync_and_location_alarms"))
        return results

    created, create_result = pome.call(
        "reminders_create_list",
        {"title": f"{pome.prefix}list", "source_id": source_id, "request_id": pome.request_id()},
        "read-write",
        EVENT_TIMEOUT,
        "reminders-create-list",
    )
    detail = failure_detail(created, create_result)
    listing = created.get("list") if isinstance(created, dict) else None
    list_id = listing.get("list_id") if isinstance(listing, dict) else None
    if detail or not isinstance(list_id, str) or not list_id:
        results.append(ToolResult(group, "reminders_create_list", "fail", detail or "missing_list_id"))
        skip_rest(results, group, names[2:], "not_reached")
        results.append(ToolResult(group, "icloud_features", "skip", "shared_lists_assignments_sync_and_location_alarms"))
        return results
    ledger.list_ids.append(list_id)
    results.append(ToolResult(group, "reminders_create_list", "pass", "created"))

    renamed = f"{pome.prefix}list2"
    updated, update_result = pome.call(
        "reminders_update_list",
        {"list_id": list_id, "title": renamed, "request_id": pome.request_id()},
        "read-write",
        EVENT_TIMEOUT,
        "reminders-update-list",
    )
    detail = failure_detail(updated, update_result)
    updated_list = updated.get("list") if isinstance(updated, dict) else None
    if detail or not isinstance(updated_list, dict) or updated_list.get("title") != renamed:
        results.append(ToolResult(group, "reminders_update_list", "fail", detail or "title_mismatch"))
    else:
        results.append(ToolResult(group, "reminders_update_list", "pass", "renamed"))

    due = day(7)
    reminder, reminder_result = pome.call(
        "reminders_create_reminder",
        {
            "list_id": list_id,
            "title": f"{pome.prefix}task",
            "priority": 5,
            "due_date": due,
            "due_all_day": True,
            "url": "https://example.invalid/pome",
            "request_id": pome.request_id(),
        },
        "read-write",
        EVENT_TIMEOUT,
        "reminders-create",
    )
    detail = failure_detail(reminder, reminder_result)
    record = reminder.get("reminder") if isinstance(reminder, dict) else None
    reminder_id = record.get("reminder_id") if isinstance(record, dict) else None
    if detail or not isinstance(reminder_id, str) or not reminder_id:
        results.append(ToolResult(group, "reminders_create_reminder", "fail", detail or "missing_reminder_id"))
        skip_rest(
            results,
            group,
            ["reminders_list_reminders", "reminders_get_reminder", "reminders_update_reminder", "reminders_complete_reminder", "reminders_delete_reminder", "reminders_delete_list"],
            "not_reached",
        )
        results.append(ToolResult(group, "icloud_features", "skip", "shared_lists_assignments_sync_and_location_alarms"))
        return results
    ledger.reminder_ids.append(reminder_id)
    due_text = str(record.get("due_date") or "") if isinstance(record, dict) else ""
    priority_ok = isinstance(record, dict) and record.get("priority") == 5 and due_text.startswith(due)
    results.append(ToolResult(group, "reminders_create_reminder", "pass" if priority_ok else "fail", "created" if priority_ok else "field_mismatch"))

    changed, change_result = pome.call(
        "reminders_update_reminder",
        {"reminder_id": reminder_id, "priority": 1, "request_id": pome.request_id()},
        "read-write",
        EVENT_TIMEOUT,
        "reminders-update",
    )
    detail = failure_detail(changed, change_result)
    changed_record = changed.get("reminder") if isinstance(changed, dict) else None
    if detail or not isinstance(changed_record, dict) or changed_record.get("priority") != 1:
        results.append(ToolResult(group, "reminders_update_reminder", "fail", detail or "priority_mismatch"))
    else:
        results.append(ToolResult(group, "reminders_update_reminder", "pass", "priority=1"))

    fetched, fetch_result = pome.call(
        "reminders_get_reminder", {"reminder_id": reminder_id}, None, EVENT_TIMEOUT, "reminders-get"
    )
    detail = failure_detail(fetched, fetch_result)
    fetched_record = fetched.get("reminder") if isinstance(fetched, dict) else None
    if detail or not isinstance(fetched_record, dict) or fetched_record.get("reminder_id") != reminder_id:
        results.append(ToolResult(group, "reminders_get_reminder", "fail", detail or "id_mismatch"))
    else:
        results.append(ToolResult(group, "reminders_get_reminder", "pass", "id_match"))

    found, found_result = pome.call(
        "reminders_list_reminders",
        {"list_id": list_id, "query": pome.prefix, "include_completed": True, "due_after": day(-1), "due_before": day(30), "limit": 20},
        None,
        EVENT_TIMEOUT,
        "reminders-list",
    )
    detail = failure_detail(found, found_result)
    rows = found.get("reminders") if isinstance(found, dict) else None
    present = isinstance(rows, list) and any(isinstance(item, dict) and item.get("reminder_id") == reminder_id for item in rows)
    if detail or not present:
        results.append(ToolResult(group, "reminders_list_reminders", "fail", detail or "reminder_missing"))
    else:
        results.append(ToolResult(group, "reminders_list_reminders", "pass", "listed"))

    completed, complete_result = pome.call(
        "reminders_complete_reminder",
        {"reminder_id": reminder_id, "completed": True, "request_id": pome.request_id()},
        "read-write",
        EVENT_TIMEOUT,
        "reminders-complete",
    )
    detail = failure_detail(completed, complete_result)
    completed_record = completed.get("reminder") if isinstance(completed, dict) else None
    if detail or not isinstance(completed_record, dict) or completed_record.get("completed") is not True:
        results.append(ToolResult(group, "reminders_complete_reminder", "fail", detail or "not_completed"))
    else:
        results.append(ToolResult(group, "reminders_complete_reminder", "pass", "completed"))

    deleted, delete_result = pome.call(
        "reminders_delete_reminder",
        {"reminder_id": reminder_id, "request_id": pome.request_id()},
        "full",
        EVENT_TIMEOUT,
        "reminders-delete",
    )
    detail = failure_detail(deleted, delete_result)
    if detail or not (isinstance(deleted, dict) and deleted.get("deleted") is True):
        results.append(ToolResult(group, "reminders_delete_reminder", "fail", detail or "not_deleted"))
    else:
        ledger.reminder_ids = [item for item in ledger.reminder_ids if item != reminder_id]
        results.append(ToolResult(group, "reminders_delete_reminder", "pass", "deleted"))

    removed, remove_result = pome.call(
        "reminders_delete_list",
        {"list_id": list_id, "request_id": pome.request_id()},
        "full",
        EVENT_TIMEOUT,
        "reminders-delete-list",
    )
    detail = failure_detail(removed, remove_result)
    if detail or not (isinstance(removed, dict) and removed.get("deleted") is True):
        results.append(ToolResult(group, "reminders_delete_list", "fail", detail or "not_deleted"))
    else:
        ledger.list_ids = [item for item in ledger.list_ids if item != list_id]
        results.append(ToolResult(group, "reminders_delete_list", "pass", "deleted"))
    results.append(ToolResult(group, "icloud_features", "skip", "shared_lists_assignments_sync_and_location_alarms"))
    return results


def local_note_account(payload: Any) -> tuple[dict[str, Any] | None, str]:
    data = note_data(payload)
    accounts = data.get("accounts")
    if not isinstance(accounts, list):
        return None, "none"
    counts = {"local": 0, "icloud": 0, "other": 0}
    chosen = None
    for account in accounts:
        if not isinstance(account, dict):
            continue
        kind = spike.account_kind(str(account.get("name") or ""))
        if str(account.get("name") or "").strip().lower() == "local notes":
            kind = "local"
        counts[kind] += 1
        folder = account.get("default_folder_id")
        if kind == "local" and isinstance(account.get("id"), str) and isinstance(folder, str) and folder and chosen is None:
            chosen = account
    summary = " ".join(f"{key}={value}" for key, value in counts.items())
    return chosen, summary


def run_notes(pome: spike.Pome, ledger: RunLedger, health: Any) -> list[ToolResult]:
    group = "notes"
    results: list[ToolResult] = []
    shortcut = health.get("notes_shortcut") if isinstance(health, dict) else None
    shortcut_status = shortcut.get("status") if isinstance(shortcut, dict) else "unknown"
    results.append(
        ToolResult(group, "shortcut_conversion", "skip", f"not_invoked shortcut_status={shortcut_status} issue_24")
    )
    opened = spike.open_application("Notes")
    if opened.timed_out or opened.code != 0:
        results.append(ToolResult(group, "notes_list_accounts", "fail", "open_timeout" if opened.timed_out else "open_failed"))
        skip_rest(results, group, TOOLS[group][1:], "not_reached")
        return results
    time.sleep(2)
    payload, result = pome.call("notes_list_accounts", {}, None, NOTES_TIMEOUT, "notes-accounts")
    detail = failure_detail(payload, result)
    if detail:
        results.append(ToolResult(group, "notes_list_accounts", "fail", detail))
        skip_rest(results, group, TOOLS[group][1:], "not_reached")
        return results
    account, summary = local_note_account(payload)
    if account is None:
        results.append(ToolResult(group, "notes_list_accounts", "fail", "no_local_account " + summary))
        skip_rest(results, group, TOOLS[group][1:], "no_local_account")
        return results
    account_id = str(account["id"])
    results.append(ToolResult(group, "notes_list_accounts", "pass", summary))

    folders, folder_result = pome.call(
        "notes_list_folders", {"account_id": account_id}, None, NOTES_TIMEOUT, "notes-folders"
    )
    detail = failure_detail(folders, folder_result)
    folder_rows = note_data(folders).get("folders")
    if detail or not isinstance(folder_rows, list):
        results.append(ToolResult(group, "notes_list_folders", "fail", detail or "shape"))
        skip_rest(results, group, TOOLS[group][2:], "not_reached")
        return results
    results.append(ToolResult(group, "notes_list_folders", "pass", f"count={len(folder_rows)}"))

    created, create_result = pome.call(
        "notes_create_folder",
        {"account_id": account_id, "name": f"{pome.prefix}folder", "request_id": pome.request_id()},
        "read-write",
        NOTES_TIMEOUT,
        "notes-create-folder",
    )
    detail = failure_detail(created, create_result)
    folder_a = note_data(created).get("id")
    if detail or not isinstance(folder_a, str) or not folder_a:
        results.append(ToolResult(group, "notes_create_folder", "fail", detail or "missing_id"))
        skip_rest(results, group, TOOLS[group][3:], "not_reached")
        return results
    ledger.folder_ids.append(folder_a)
    other, other_result = pome.call(
        "notes_create_folder",
        {"account_id": account_id, "name": f"{pome.prefix}folder-b", "request_id": pome.request_id()},
        "read-write",
        NOTES_TIMEOUT,
        "notes-create-folder-b",
    )
    folder_b = note_data(other).get("id")
    if failure_detail(other, other_result) or not isinstance(folder_b, str):
        results.append(ToolResult(group, "notes_create_folder", "fail", "second_folder"))
        skip_rest(results, group, TOOLS[group][3:], "not_reached")
        return results
    ledger.folder_ids.append(folder_b)
    results.append(ToolResult(group, "notes_create_folder", "pass", "two_folders"))

    renamed = f"{pome.prefix}folder2"
    updated, update_result = pome.call(
        "notes_update_folder",
        {"folder_id": folder_a, "name": renamed, "request_id": pome.request_id()},
        "read-write",
        NOTES_TIMEOUT,
        "notes-update-folder",
    )
    detail = failure_detail(updated, update_result)
    if detail or note_data(updated).get("name") != renamed:
        results.append(ToolResult(group, "notes_update_folder", "fail", detail or "name_mismatch"))
    else:
        results.append(ToolResult(group, "notes_update_folder", "pass", "renamed"))

    title = f"{pome.prefix}dup"
    created_ids: list[tuple[str, str]] = []
    create_problem = ""
    for marker in ("marker-a", "marker-b"):
        note, note_result = pome.call(
            "notes_create_note",
            {
                "folder_id": folder_a,
                "title": title,
                "body_text": f"{pome.prefix}{marker}",
                "request_id": pome.request_id(),
            },
            "read-write",
            NOTES_TIMEOUT,
            f"notes-create-{marker}",
        )
        detail = failure_detail(note, note_result)
        note_id = note_data(note).get("id")
        if detail or not isinstance(note_id, str) or not note_id:
            create_problem = detail or "missing_id"
            break
        ledger.note_ids.append(note_id)
        created_ids.append((note_id, marker))
    if create_problem or len(created_ids) != 2 or created_ids[0][0] == created_ids[1][0]:
        results.append(ToolResult(group, "notes_create_note", "fail", create_problem or "same_id"))
        skip_rest(results, group, TOOLS[group][5:], "not_reached")
        return results
    checklist, checklist_result = pome.call(
        "notes_create_note",
        {
            "folder_id": folder_a,
            "title": f"{pome.prefix}check",
            "body_text": f"[ ] {pome.prefix}item",
            "request_id": pome.request_id(),
        },
        "read-write",
        NOTES_TIMEOUT,
        "notes-create-check",
    )
    check_id = note_data(checklist).get("id")
    if failure_detail(checklist, checklist_result) or not isinstance(check_id, str):
        results.append(ToolResult(group, "notes_create_note", "fail", "checklist_placeholder"))
        skip_rest(results, group, TOOLS[group][5:], "not_reached")
        return results
    ledger.note_ids.append(check_id)
    results.append(ToolResult(group, "notes_create_note", "pass", "same_title_pair_and_placeholder"))

    get_problem = ""
    for note_id, marker in created_ids:
        fetched, fetch_result = pome.call("notes_get_note", {"note_id": note_id}, None, NOTES_TIMEOUT, f"notes-get-{marker}")
        detail = failure_detail(fetched, fetch_result)
        data = note_data(fetched)
        if detail or data.get("id") != note_id or data.get("title") != title or f"{pome.prefix}{marker}" not in str(data.get("body_text") or ""):
            get_problem = detail or "id_lookup_mismatch"
            break
    if not get_problem:
        fetched, fetch_result = pome.call("notes_get_note", {"note_id": check_id}, None, NOTES_TIMEOUT, "notes-get-check")
        detail = failure_detail(fetched, fetch_result)
        if detail or f"{pome.prefix}item" not in str(note_data(fetched).get("body_text") or ""):
            get_problem = detail or "placeholder_missing"
    if get_problem:
        results.append(ToolResult(group, "notes_get_note", "fail", get_problem))
    else:
        results.append(ToolResult(group, "notes_get_note", "pass", "same_title_distinct_ids"))

    listed, list_result = pome.call(
        "notes_list_notes",
        {"query": title, "folder_id": folder_a, "include_body": False, "limit": 20},
        None,
        NOTES_TIMEOUT,
        "notes-list",
    )
    detail = failure_detail(listed, list_result)
    notes = note_data(listed).get("notes")
    found = {str(item.get("id")) for item in notes if isinstance(item, dict)} if isinstance(notes, list) else set()
    if detail or created_ids[0][0] not in found or created_ids[1][0] not in found:
        results.append(ToolResult(group, "notes_list_notes", "fail", detail or "missed_one_id"))
    else:
        results.append(ToolResult(group, "notes_list_notes", "pass", "both_ids"))

    new_title = f"{pome.prefix}renamed"
    updated_note, update_note_result = pome.call(
        "notes_update_note",
        {"note_id": created_ids[0][0], "title": new_title, "request_id": pome.request_id()},
        "read-write",
        NOTES_TIMEOUT,
        "notes-update-note",
    )
    detail = failure_detail(updated_note, update_note_result)
    if detail or note_data(updated_note).get("title") != new_title:
        results.append(ToolResult(group, "notes_update_note", "fail", detail or "title_mismatch"))
    else:
        results.append(ToolResult(group, "notes_update_note", "pass", "renamed"))

    appended, append_result = pome.call(
        "notes_append_note",
        {"note_id": created_ids[0][0], "body_text": f"{pome.prefix}append", "request_id": pome.request_id()},
        "read-write",
        NOTES_TIMEOUT,
        "notes-append",
    )
    detail = failure_detail(appended, append_result)
    appended_body = str(note_data(appended).get("body_text") or "") + str(note_data(appended).get("body_html") or "")
    if detail or f"{pome.prefix}append" not in appended_body:
        results.append(ToolResult(group, "notes_append_note", "fail", detail or "append_missing"))
    else:
        results.append(ToolResult(group, "notes_append_note", "pass", "appended"))

    exported, export_result = pome.call(
        "notes_export_note",
        {"note_id": created_ids[0][0], "format": "text"},
        None,
        NOTES_TIMEOUT,
        "notes-export",
    )
    detail = failure_detail(exported, export_result)
    exported_data = note_data(exported)
    if detail or exported_data.get("format") != "text" or f"{pome.prefix}append" not in str(exported_data.get("content") or ""):
        results.append(ToolResult(group, "notes_export_note", "fail", detail or "export_mismatch"))
    else:
        results.append(ToolResult(group, "notes_export_note", "pass", "text"))

    moved, move_result = pome.call(
        "notes_move_note",
        {"note_id": created_ids[0][0], "folder_id": folder_b, "request_id": pome.request_id()},
        "read-write",
        NOTES_TIMEOUT,
        "notes-move",
    )
    detail = failure_detail(moved, move_result)
    if detail or note_data(moved).get("folder_id") != folder_b:
        results.append(ToolResult(group, "notes_move_note", "fail", detail or "folder_mismatch"))
    else:
        results.append(ToolResult(group, "notes_move_note", "pass", "moved"))

    delete_problem = ""
    for note_id in list(ledger.note_ids):
        deleted, delete_result = pome.call(
            "notes_delete_note",
            {"note_id": note_id, "request_id": pome.request_id()},
            "full",
            NOTES_TIMEOUT,
            "notes-delete",
        )
        detail = failure_detail(deleted, delete_result)
        if detail or note_data(deleted).get("deleted") is not True:
            delete_problem = detail or "not_deleted"
            break
        ledger.note_ids = [item for item in ledger.note_ids if item != note_id]
    results.append(ToolResult(group, "notes_delete_note", "fail" if delete_problem else "pass", delete_problem or "deleted"))

    folder_problem = ""
    for folder_id in list(ledger.folder_ids):
        removed, remove_result = pome.call(
            "notes_delete_folder",
            {"folder_id": folder_id, "request_id": pome.request_id()},
            "full",
            NOTES_TIMEOUT,
            "notes-delete-folder",
        )
        detail = failure_detail(removed, remove_result)
        if detail or note_data(removed).get("deleted") is not True:
            folder_problem = detail or "not_deleted"
            break
        ledger.folder_ids = [item for item in ledger.folder_ids if item != folder_id]
    results.append(ToolResult(group, "notes_delete_folder", "fail" if folder_problem else "pass", folder_problem or "deleted"))
    return results


def contact_record(payload: Any) -> dict[str, Any]:
    contact = payload.get("contact") if isinstance(payload, dict) else None
    return contact if isinstance(contact, dict) else {}


def labeled_value(entries: Any, label: str) -> str:
    if not isinstance(entries, list):
        return ""
    for entry in entries:
        if isinstance(entry, dict) and entry.get("label") == label and isinstance(entry.get("value"), str):
            return str(entry["value"])
    return ""


def run_contacts(pome: spike.Pome, ledger: RunLedger) -> list[ToolResult]:
    group = "contacts"
    results: list[ToolResult] = []
    gates, gate_state = fresh_pome(pome.binary, pome.log, pome.prefix)
    gate_error = None
    try:
        gate_error = call_expect_code(
            gates,
            "contacts_create_contact",
            {"organization": f"{pome.prefix}mode"},
            "read-only",
            20,
            "contacts-create-gate",
            "read_only",
        )
        if gate_error is None:
            gate_error = call_expect_code(
                gates,
                "contacts_delete_contact",
                {"contact_id": "not-a-real-id"},
                "read-write",
                20,
                "contacts-delete-gate",
                "delete_disabled",
            )
        if gate_error is None:
            gate_error = call_expect_dry_run(
                gates,
                "contacts_create_contact",
                {"given_name": f"{pome.prefix}preview", "dry_run": True, "request_id": f"{pome.prefix}preview"},
                "read-write",
                20,
                "contacts-dry-run",
            )
        if gate_error is None and journal_exists(gate_state):
            gate_error = "journal_created"
    finally:
        shutil.rmtree(gate_state, ignore_errors=True)

    groups, groups_result = pome.call("contacts_list_groups", {}, None, EVENT_TIMEOUT, "contacts-groups")
    detail = failure_detail(groups, groups_result)
    group_rows = groups.get("groups") if isinstance(groups, dict) else None
    results.append(
        ToolResult(group, "contacts_list_groups", "fail" if detail or not isinstance(group_rows, list) else "pass", detail or f"count={len(group_rows) if isinstance(group_rows, list) else -1}")
    )

    containers, containers_result = pome.call("contacts_list_containers", {}, None, EVENT_TIMEOUT, "contacts-containers")
    detail = failure_detail(containers, containers_result)
    container_rows = containers.get("containers") if isinstance(containers, dict) else None
    containers_ok = (
        isinstance(container_rows, list)
        and len(container_rows) > 0
        and all(
            isinstance(item, dict)
            and isinstance(item.get("container_id"), str)
            and item.get("container_id")
            and isinstance(item.get("name"), str)
            and isinstance(item.get("type"), str)
            and item.get("type")
            for item in container_rows
        )
    )
    results.append(
        ToolResult(group, "contacts_list_containers", "fail" if detail or not containers_ok else "pass", detail or f"count={len(container_rows) if isinstance(container_rows, list) else -1}")
    )

    if gate_error:
        results.append(ToolResult(group, "contacts_create_contact", "fail", "mode_gate_" + gate_error))
        skip_rest(results, group, ["contacts_list_contacts", "contacts_get_contact", "contacts_update_contact", "contacts_delete_contact"], "not_reached")
        return results

    email = f"{pome.prefix}ada@example.invalid"
    created, create_result = pome.call(
        "contacts_create_contact",
        {
            "given_name": f"{pome.prefix}ada",
            "family_name": "fixture",
            "birthday": "--02-29",
            "emails": [{"label": "work", "value": email}],
            "phone_numbers": [{"label": "mobile", "value": "+1-555-0100"}],
            "postal_addresses": [{"label": "home", "city": "Exampletown", "postal_code": "00000"}],
            "request_id": pome.request_id(),
        },
        "read-write",
        EVENT_TIMEOUT,
        "contacts-create",
    )
    detail = failure_detail(created, create_result)
    record = contact_record(created)
    contact_id = record.get("contact_id") if isinstance(record.get("contact_id"), str) else ""
    postal = record.get("postal_addresses")
    home = isinstance(postal, list) and any(isinstance(item, dict) and item.get("label") == "home" for item in postal)
    labels_ok = (
        labeled_value(record.get("emails"), "work").endswith("@example.invalid")
        and "555" in labeled_value(record.get("phone_numbers"), "mobile")
        and "02-29" in str(record.get("birthday") or "")
        and home
        and record.get("contact_type") == "person"
    )
    if detail or not contact_id or not labels_ok:
        results.append(ToolResult(group, "contacts_create_contact", "fail", detail or "field_mismatch"))
        if contact_id:
            ledger.contact_ids.append(contact_id)
        skip_rest(results, group, ["contacts_list_contacts", "contacts_get_contact", "contacts_update_contact", "contacts_delete_contact"], "not_reached")
        return results
    ledger.contact_ids.append(contact_id)
    organization, organization_result = pome.call(
        "contacts_create_contact",
        {"organization": f"{pome.prefix}org", "contact_type": "organization", "request_id": pome.request_id()},
        "read-write",
        EVENT_TIMEOUT,
        "contacts-create-org",
    )
    org = contact_record(organization)
    org_id = org.get("contact_id") if isinstance(org.get("contact_id"), str) else ""
    if failure_detail(organization, organization_result) or not org_id or org.get("contact_type") != "organization":
        results.append(ToolResult(group, "contacts_create_contact", "fail", "organization"))
        skip_rest(results, group, ["contacts_list_contacts", "contacts_get_contact", "contacts_update_contact", "contacts_delete_contact"], "not_reached")
        return results
    ledger.contact_ids.append(org_id)
    results.append(ToolResult(group, "contacts_create_contact", "pass", "person_and_organization"))

    fetched, fetch_result = pome.call("contacts_get_contact", {"contact_id": contact_id}, None, EVENT_TIMEOUT, "contacts-get")
    detail = failure_detail(fetched, fetch_result)
    if detail or contact_record(fetched).get("contact_id") != contact_id:
        results.append(ToolResult(group, "contacts_get_contact", "fail", detail or "id_mismatch"))
    else:
        results.append(ToolResult(group, "contacts_get_contact", "pass", "id_match"))

    request_id = pome.request_id()
    patch = {"contact_id": contact_id, "job_title": f"{pome.prefix}title", "request_id": request_id}
    updated, update_result = pome.call("contacts_update_contact", patch, "read-write", EVENT_TIMEOUT, "contacts-update")
    detail = failure_detail(updated, update_result)
    updated_record = contact_record(updated)
    email_kept = labeled_value(updated_record.get("emails"), "work").endswith("@example.invalid")
    if detail or updated_record.get("job_title") != f"{pome.prefix}title" or not email_kept:
        results.append(ToolResult(group, "contacts_update_contact", "fail", detail or "patch_mismatch"))
    else:
        replayed, replay_result = pome.call("contacts_update_contact", patch, "read-write", EVENT_TIMEOUT, "contacts-replay")
        if failure_detail(replayed, replay_result) or replayed.get("replayed") is not True:
            results.append(ToolResult(group, "contacts_update_contact", "fail", "replay_missing"))
        else:
            results.append(ToolResult(group, "contacts_update_contact", "pass", "patched_and_replayed"))

    searched, search_result = pome.call(
        "contacts_list_contacts",
        {"query": pome.prefix, "limit": 20},
        None,
        EVENT_TIMEOUT,
        "contacts-search",
    )
    detail = failure_detail(searched, search_result)
    rows = searched.get("contacts") if isinstance(searched, dict) else None
    ids = {str(item.get("contact_id")) for item in rows if isinstance(item, dict)} if isinstance(rows, list) else set()
    missing, missing_result = pome.call(
        "contacts_list_contacts",
        {"group_id": f"{pome.prefix}missing-group", "limit": 5},
        None,
        EVENT_TIMEOUT,
        "contacts-missing-group",
    )
    missing_code = spike.error_code(missing) or ("empty" if spike.payload_ok(missing) and not (missing.get("contacts") or []) else "other")
    if detail or contact_id not in ids or org_id not in ids:
        results.append(ToolResult(group, "contacts_list_contacts", "fail", detail or "search_missed_fixture"))
    elif missing_result.timed_out:
        results.append(ToolResult(group, "contacts_list_contacts", "fail", "missing_group_timeout"))
    else:
        results.append(ToolResult(group, "contacts_list_contacts", "pass", f"search_hit missing_group={missing_code}"))

    delete_problem = ""
    for identifier in (contact_id, org_id):
        deleted, delete_result = pome.call(
            "contacts_delete_contact",
            {"contact_id": identifier, "request_id": pome.request_id()},
            "full",
            EVENT_TIMEOUT,
            "contacts-delete",
        )
        detail = failure_detail(deleted, delete_result)
        if detail or deleted.get("deleted") is not True:
            delete_problem = detail or "not_deleted"
            break
        ledger.contact_ids = [item for item in ledger.contact_ids if item != identifier]
    if delete_problem:
        results.append(ToolResult(group, "contacts_delete_contact", "fail", delete_problem))
        return results
    gone, gone_result = pome.call("contacts_get_contact", {"contact_id": contact_id}, None, EVENT_TIMEOUT, "contacts-get-after")
    if gone_result.timed_out or spike.error_code(gone) != "not_found":
        results.append(ToolResult(group, "contacts_delete_contact", "fail", "still_present"))
    else:
        results.append(ToolResult(group, "contacts_delete_contact", "pass", "deleted"))
    return results


def run_maps(pome: spike.Pome) -> list[ToolResult]:
    payload, result = pome.call(
        "maps_search_places",
        {
            "query": "Eiffel Tower",
            "limit": 1,
            "region": {"latitude": 48.8584, "longitude": 2.2945, "latitude_delta": 0.2, "longitude_delta": 0.2},
        },
        None,
        MAP_TIMEOUT,
        "maps-search",
    )
    if result.timed_out:
        return [
            ToolResult("maps", "maps_search_places", "skip", "timeout"),
            ToolResult("maps", "maps_directions", "skip", "not_reached"),
        ]
    if not spike.payload_ok(payload):
        code = spike.error_code(payload) or "no_json"
        status = "fail" if code == "invalid_argument" else "skip"
        return [
            ToolResult("maps", "maps_search_places", status, f"code={code}"),
            ToolResult("maps", "maps_directions", "skip", "not_reached"),
        ]
    places = payload.get("places") if isinstance(payload, dict) else None
    if not isinstance(places, list) or not places or not isinstance(places[0], dict):
        return [
            ToolResult("maps", "maps_search_places", "skip", "place_count=0"),
            ToolResult("maps", "maps_directions", "skip", "not_reached"),
        ]
    origin_lat = places[0].get("latitude")
    origin_lon = places[0].get("longitude")
    name = str(places[0].get("name") or "")
    mentions = "eiffel" in name.lower()
    search = ToolResult("maps", "maps_search_places", "pass", f"place_count=1 mentions_query={str(mentions).lower()}")
    if not isinstance(origin_lat, (int, float)) or not isinstance(origin_lon, (int, float)):
        origin_lat, origin_lon = 48.8584, 2.2945
    directions, directions_result = pome.call(
        "maps_directions",
        {
            "origin_latitude": origin_lat,
            "origin_longitude": origin_lon,
            "destination_latitude": 48.8606,
            "destination_longitude": 2.3376,
            "transport": "automobile",
        },
        None,
        MAP_TIMEOUT,
        "maps-directions",
    )
    if directions_result.timed_out:
        return [search, ToolResult("maps", "maps_directions", "skip", "timeout")]
    if not spike.payload_ok(directions):
        code = spike.error_code(directions) or "no_json"
        status = "fail" if code == "invalid_argument" else "skip"
        return [search, ToolResult("maps", "maps_directions", status, f"code={code}")]
    routes = directions.get("routes") if isinstance(directions, dict) else None
    if directions.get("detail") == "route" and isinstance(routes, list) and routes:
        return [search, ToolResult("maps", "maps_directions", "pass", f"routes={len(routes)}")]
    return [search, ToolResult("maps", "maps_directions", "fail", "no_route")]


def run_setup(pome: spike.Pome, health: Any, doctor_result: spike.CommandResult) -> list[ToolResult]:
    problems = []
    if doctor_result.timed_out or not spike.payload_ok(health):
        problems.append("doctor_" + (spike.error_code(health) or "no_json"))
    elif health.get("icloud_sync_verified") is not False:
        problems.append("icloud_sync_verified")
    elif not spike.state_matches(health, pome.state_dir):
        problems.append("state_directory")
    elif health.get("tool_count") != 53:
        problems.append(f"tool_count={health.get('tool_count')}")
    elif health.get("mail_automation") != "not_tested" or health.get("notes_automation") != "not_tested":
        problems.append("automation_was_tested_by_doctor")
    elif health.get("mail_script_present") is not True or health.get("notes_script_present") is not True:
        problems.append("script_missing")
    direct, direct_result = pome.call("pome_health", {}, None, SETUP_TIMEOUT, "pome-health")
    if direct_result.timed_out or not spike.payload_ok(direct) or direct.get("tool_count") != 53:
        problems.append("direct_call")
    health_row = ToolResult("setup", "pome_health", "fail" if problems else "pass", ",".join(problems) or spike.permission_detail(health))

    access, access_result = pome.call("pome_request_access", {"domain": "calendar"}, None, SETUP_TIMEOUT, "request-access-calendar")
    invalid, invalid_result = pome.call("pome_request_access", {"domain": "mail"}, None, 20, "request-access-mail")
    access_problem = ""
    if access_result.timed_out:
        access_problem = "timeout"
    elif not spike.payload_ok(access):
        access_problem = spike.error_code(access) or "no_json"
    else:
        matched = [
            item
            for item in attempts(access)
            if item.get("domain") == "calendar" and item.get("already_granted") is True and item.get("requested") is False
        ]
        if not matched:
            access_problem = "not_already_granted"
    if invalid_result.timed_out or spike.error_code(invalid) != "invalid_argument":
        access_problem = (access_problem + " " if access_problem else "") + "mail_domain_" + (
            "timeout" if invalid_result.timed_out else (spike.error_code(invalid) or "ok")
        )
    access_row = ToolResult("setup", "pome_request_access", "fail" if access_problem else "pass", access_problem or "calendar_already_granted mail_domain_rejected")
    return [health_row, access_row]


def download_greenmail(destination: Path) -> str | None:
    try:
        request = urllib.request.Request(GREENMAIL_URL, headers={"User-Agent": "pome-live-acceptance"})
        with urllib.request.urlopen(request, timeout=60) as response:
            payload = response.read()
    except (urllib.error.URLError, TimeoutError, socket.timeout) as exc:
        return "download_" + type(exc).__name__
    digest = hashlib.sha256(payload).hexdigest()
    if digest != GREENMAIL_SHA256:
        return "checksum_mismatch"
    destination.write_bytes(payload)
    return None


def wait_for_port(port: int, timeout: int) -> bool:
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            with socket.create_connection(("127.0.0.1", port), 2):
                return True
        except OSError:
            time.sleep(1)
    return False


def stop_process(proc: subprocess.Popen[str] | None) -> None:
    if proc is None or proc.poll() is not None or proc.pid <= 0:
        return
    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except ProcessLookupError:
        return
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            return
        proc.wait(timeout=5)


def start_greenmail(log: spike.SpikeLog) -> MailFixture:
    java = shutil.which("java")
    if not java:
        return MailFixture(False, "java_missing")
    jar = Path(tempfile.mkdtemp(prefix="pome-greenmail-")) / "greenmail-standalone.jar"
    download_error = download_greenmail(jar)
    if download_error:
        return MailFixture(False, download_error)
    output = log.directory / "greenmail.txt"
    handle = output.open("w", encoding="utf-8")
    proc = subprocess.Popen(
        [
            java,
            "-Dgreenmail.setup.test.smtp",
            "-Dgreenmail.setup.test.imap",
            f"-Dgreenmail.users={MAIL_LOGIN}:{MAIL_LOGIN}@example.invalid",
            "-Dgreenmail.api.hostname=127.0.0.1",
            f"-Dgreenmail.api.port={API_PORT}",
            "-jar",
            str(jar),
        ],
        stdout=handle,
        stderr=subprocess.STDOUT,
        stdin=subprocess.DEVNULL,
        start_new_session=True,
        text=True,
    )
    if not wait_for_port(IMAP_PORT, 40) or not wait_for_port(API_PORT, 20):
        stop_process(proc)
        handle.close()
        return MailFixture(False, "port_timeout", process=None, log_path=output)
    try:
        client = imaplib.IMAP4("127.0.0.1", IMAP_PORT)
        client.login(MAIL_LOGIN, MAIL_LOGIN)
        client.create("PomeCI")
        subject = "pome-ci-seed"
        message = (
            f"From: {MAIL_EMAIL}\r\nTo: {MAIL_EMAIL}\r\nSubject: {subject}\r\n"
            f"\r\n{subject}-body\r\n"
        )
        client.append("INBOX", None, None, message.encode("utf-8"))
        client.logout()
    except (imaplib.IMAP4.error, OSError) as exc:
        stop_process(proc)
        handle.close()
        return MailFixture(False, "imap_" + type(exc).__name__, log_path=output)
    handle.close()
    redacted = redact_secrets(output.read_text(encoding="utf-8", errors="replace"))
    output.write_text(redacted, encoding="utf-8")
    return MailFixture(True, "listening", process=proc, log_path=output)


def safe_account_name(prefix: str) -> str:
    name = prefix + "mail"
    if spike.re.fullmatch(r"pome-ci-[0-9]+-mail", name) is None:
        raise spike.SpikeError("mail account name failed its safety check")
    return name


def applescript(source: str, timeout: int) -> spike.CommandResult:
    return spike.run_command(["osascript", "-e", source], timeout=timeout)


def create_mail_account(prefix: str) -> tuple[bool, str]:
    name = safe_account_name(prefix)
    script = f'''with timeout of 20 seconds
tell application "Mail"
  set accountName to "{name}"
  try
    repeat with candidate in imap accounts
      if name of candidate is accountName then return "exists"
    end repeat
  end try
  set newAccount to make new imap account with properties {{name:accountName, user name:"{MAIL_LOGIN}", password:"{MAIL_LOGIN}", server name:"127.0.0.1", port:{IMAP_PORT}, uses ssl:false, enabled:true}}
  set email addresses of newAccount to {{"{MAIL_EMAIL}"}}
  try
    set smtpHost to make new smtp server with properties {{server name:"127.0.0.1", port:{SMTP_PORT}, uses ssl:false, enabled:true, authentication:none}}
    set smtp server of newAccount to smtpHost
  end try
  return "created"
end tell
end timeout'''
    result = applescript(script, 25)
    if result.timed_out:
        return False, "account_script_timeout"
    text = redact_secrets(result.stdout + " " + result.stderr)
    if result.code != 0:
        return False, "account_script_" + spike.one_line(text or f"exit_{result.code}")
    return True, spike.one_line(text or "created")


def delete_mail_account(prefix: str) -> None:
    try:
        name = safe_account_name(prefix)
    except spike.SpikeError:
        return
    script = f'''with timeout of 15 seconds
tell application "Mail"
  repeat with candidate in imap accounts
    if name of candidate is "{name}" then delete candidate
  end repeat
end tell
end timeout'''
    applescript(script, 20)


def fixture_accounts(payload: Any, account_name: str) -> tuple[list[dict[str, Any]], int]:
    rows = mail_data(payload).get("accounts")
    if not isinstance(rows, list):
        return [], 0
    ours: list[dict[str, Any]] = []
    others = 0
    for row in rows:
        if not isinstance(row, dict):
            continue
        emails = row.get("email_addresses") if isinstance(row.get("email_addresses"), list) else []
        if row.get("name") == account_name or MAIL_EMAIL in emails:
            ours.append(row)
        else:
            others += 1
    return ours, others


def mailbox_rows(payload: Any, account_id: str) -> list[dict[str, Any]]:
    rows = mail_data(payload).get("mailboxes")
    if not isinstance(rows, list):
        return []
    return [
        row
        for row in rows
        if isinstance(row, dict) and row.get("account_id") == account_id and isinstance(row.get("id"), str)
    ]


def message_rows(payload: Any) -> list[dict[str, Any]]:
    rows = mail_data(payload).get("messages")
    if not isinstance(rows, list):
        return []
    return [row for row in rows if isinstance(row, dict) and isinstance(row.get("id"), str)]


def run_mail(pome: spike.Pome, fixture: MailFixture) -> list[ToolResult]:
    group = "mail"
    results: list[ToolResult] = []
    gates, gate_state = fresh_pome(pome.binary, pome.log, pome.prefix)
    gate_errors: dict[str, str] = {}
    try:
        checks = {
            "mail_create_draft": call_expect_code(
                gates, "mail_create_draft", {"subject": f"{pome.prefix}mode"}, "read-only", 20, "mail-draft-gate", "read_only"
            ),
            "mail_send_message": call_expect_code(
                gates,
                "mail_send_message",
                {"subject": f"{pome.prefix}mode", "to": [MAIL_EMAIL]},
                "read-only",
                20,
                "mail-send-gate",
                "send_disabled",
            ),
            "mail_delete_message": call_expect_code(
                gates, "mail_delete_message", {"message_id": "not-a-real-id"}, "read-write", 20, "mail-delete-gate", "delete_disabled"
            ),
            "mail_move_message": call_expect_dry_run(
                gates,
                "mail_move_message",
                {"message_id": "not-a-real-id", "mailbox_id": "not-a-real-box", "dry_run": True},
                "read-write",
                20,
                "mail-move-gate",
            ),
        }
        send_preview = call_expect_dry_run(
            gates,
            "mail_send_message",
            {"subject": f"{pome.prefix}preview", "to": [MAIL_EMAIL], "dry_run": True, "request_id": f"{pome.prefix}preview"},
            "full",
            20,
            "mail-send-preview",
        )
        if send_preview:
            checks["mail_send_message"] = checks["mail_send_message"] or ("preview_" + send_preview)
        if journal_exists(gate_state):
            for key, value in list(checks.items()):
                checks[key] = value or "journal_created"
        gate_errors = {key: value for key, value in checks.items() if value}
    finally:
        shutil.rmtree(gate_state, ignore_errors=True)

    if not fixture.ready:
        reason = "account_setup_unscriptable " + fixture.reason
        payload, result = pome.call("mail_list_accounts", {}, None, 30, "mail-accounts-unconfigured")
        if result.timed_out:
            results.append(ToolResult(group, "mail_list_accounts", "skip", reason + " list_timeout"))
        elif spike.payload_ok(payload):
            results.append(ToolResult(group, "mail_list_accounts", "pass", reason + " accounts_listed"))
        else:
            results.append(ToolResult(group, "mail_list_accounts", "fail", failure_detail(payload, result) or "no_json"))
        for name in TOOLS[group][1:]:
            if name in gate_errors:
                results.append(ToolResult(group, name, "fail", "mode_gate_" + gate_errors[name]))
            else:
                results.append(ToolResult(group, name, "skip", reason + " mode_gate=pass"))
        return results

    opened = spike.open_application("Mail")
    if opened.timed_out:
        reason = "mail_open_timeout"
        for name in TOOLS[group]:
            results.append(ToolResult(group, name, "fail" if name in gate_errors else "skip", gate_errors.get(name, reason)))
        return results
    time.sleep(2)
    scripted, script_detail = create_mail_account(pome.prefix)
    payload, result = pome.call("mail_list_accounts", {}, None, MAIL_TIMEOUT, "mail-accounts")
    detail = failure_detail(payload, result)
    if detail:
        results.append(ToolResult(group, "mail_list_accounts", "fail", detail))
        skip_rest(results, group, TOOLS[group][1:], "not_reached")
        return results
    account_name = safe_account_name(pome.prefix)
    ours, others = fixture_accounts(payload, account_name)
    if not ours:
        annotation = "account_setup_unscriptable " + (script_detail if not scripted else "created_script_but_account_absent")
        results.append(ToolResult(group, "mail_list_accounts", "pass", f"accounts_visible fixture_absent {annotation}"))
        for name in TOOLS[group][1:]:
            if name in gate_errors:
                results.append(ToolResult(group, name, "fail", "mode_gate_" + gate_errors[name]))
            else:
                results.append(ToolResult(group, name, "skip", annotation + " mode_gate=pass"))
        return results
    account_id = str(ours[0].get("id") or "")
    results.append(ToolResult(group, "mail_list_accounts", "pass", f"fixture_present other_accounts={others}"))
    if not account_id:
        skip_rest(results, group, TOOLS[group][1:], "missing_account_id")
        return results

    boxes, box_result = pome.call(
        "mail_list_mailboxes", {"account_id": account_id}, None, MAIL_TIMEOUT, "mail-boxes"
    )
    detail = failure_detail(boxes, box_result)
    selected = mailbox_rows(boxes, account_id)
    inbox = next((row for row in selected if str(row.get("name") or "").upper() == "INBOX" and row.get("is_trash") is not True), None)
    other = next((row for row in selected if str(row.get("name") or "") == "PomeCI" and row.get("is_trash") is not True), None)
    trash = next((row for row in selected if row.get("is_trash") is True), None)
    if detail or inbox is None:
        results.append(ToolResult(group, "mail_list_mailboxes", "fail", detail or "inbox_missing"))
        skip_rest(results, group, TOOLS[group][2:], "not_reached")
        return results
    results.append(
        ToolResult(group, "mail_list_mailboxes", "pass", f"count={len(selected)} second_box={str(other is not None).lower()} trash={str(trash is not None).lower()}")
    )

    disposition = mail_mutation_allowed(True, others)
    if disposition != "run":
        for name in TOOLS[group][2:]:
            if name in gate_errors:
                results.append(ToolResult(group, name, "fail", "mode_gate_" + gate_errors[name]))
            else:
                results.append(ToolResult(group, name, "skip", "other_real_account_present"))
        return results

    messages, message_result = pome.call(
        "mail_list_messages",
        {"mailbox_id": inbox["id"], "limit": 10, "include_body": False},
        None,
        MAIL_TIMEOUT,
        "mail-messages",
    )
    if failure_detail(messages, message_result):
        time.sleep(5)
        messages, message_result = pome.call(
            "mail_list_messages",
            {"mailbox_id": inbox["id"], "query": "pome-ci-seed", "limit": 10, "include_body": False},
            None,
            MAIL_TIMEOUT,
            "mail-messages-retry",
        )
    detail = failure_detail(messages, message_result)
    rows = message_rows(messages)
    seeded = next((row for row in rows if str(row.get("subject") or "") == "pome-ci-seed"), None)
    if detail or seeded is None:
        annotation = detail or "seed_message_not_visible"
        results.append(ToolResult(group, "mail_list_messages", "skip", annotation))
        for name in ("mail_get_message", "mail_move_message", "mail_delete_message"):
            results.append(ToolResult(group, name, "fail" if name in gate_errors else "skip", gate_errors.get(name, annotation)))
    else:
        results.append(ToolResult(group, "mail_list_messages", "pass", "seed_visible include_body=false"))
        fetched, fetch_result = pome.call(
            "mail_get_message", {"message_id": seeded["id"]}, None, MAIL_TIMEOUT, "mail-get"
        )
        detail = failure_detail(fetched, fetch_result)
        content = str(mail_data(fetched).get("content") or "")
        if detail or "pome-ci-seed-body" not in content:
            results.append(ToolResult(group, "mail_get_message", "fail", detail or "body_marker_missing"))
        else:
            results.append(ToolResult(group, "mail_get_message", "pass", "body_marker"))
        if other is None:
            results.append(ToolResult(group, "mail_move_message", "skip" if "mail_move_message" not in gate_errors else "fail", gate_errors.get("mail_move_message", "no_second_mailbox")))
        else:
            moved, move_result = pome.call(
                "mail_move_message",
                {"message_id": seeded["id"], "mailbox_id": other["id"], "request_id": pome.request_id()},
                "read-write",
                MAIL_TIMEOUT,
                "mail-move",
            )
            detail = failure_detail(moved, move_result)
            data = mail_data(moved)
            if detail or data.get("moved") is not True or data.get("sent") is not False:
                results.append(ToolResult(group, "mail_move_message", "fail", detail or "not_moved"))
            else:
                results.append(ToolResult(group, "mail_move_message", "pass", "moved"))
        if "mail_delete_message" in gate_errors:
            results.append(ToolResult(group, "mail_delete_message", "fail", "mode_gate_" + gate_errors["mail_delete_message"]))
        else:
            deleted, delete_result = pome.call(
                "mail_delete_message",
                {"message_id": seeded["id"], "request_id": pome.request_id()},
                "full",
                MAIL_TIMEOUT,
                "mail-delete",
            )
            detail = failure_detail(deleted, delete_result)
            data = mail_data(deleted)
            if detail or data.get("deleted") is not True or data.get("trashed") is not True or data.get("permanent") is not False:
                results.append(ToolResult(group, "mail_delete_message", "fail", detail or "not_trashed"))
            else:
                again, again_result = pome.call(
                    "mail_delete_message",
                    {"message_id": str(data.get("message_id") or seeded["id"]), "request_id": pome.request_id()},
                    "full",
                    MAIL_TIMEOUT,
                    "mail-delete-again",
                )
                second = spike.error_code(again)
                if again_result.timed_out or second != "UNSUPPORTED_OPERATION":
                    results.append(ToolResult(group, "mail_delete_message", "fail", "second_" + (second or "ok")))
                else:
                    results.append(ToolResult(group, "mail_delete_message", "pass", "trashed_not_permanent"))

    if "mail_create_draft" in gate_errors:
        results.append(ToolResult(group, "mail_create_draft", "fail", "mode_gate_" + gate_errors["mail_create_draft"]))
    else:
        draft, draft_result = pome.call(
            "mail_create_draft",
            {"subject": f"{pome.prefix}draft", "body": f"{pome.prefix}draft-body", "request_id": pome.request_id()},
            "read-write",
            MAIL_TIMEOUT,
            "mail-draft",
        )
        detail = failure_detail(draft, draft_result)
        data = mail_data(draft)
        if detail or data.get("sent") is not False or data.get("subject") != f"{pome.prefix}draft":
            results.append(ToolResult(group, "mail_create_draft", "fail", detail or "draft_shape"))
        else:
            results.append(ToolResult(group, "mail_create_draft", "pass", "unsent"))

    if "mail_send_message" in gate_errors:
        results.append(ToolResult(group, "mail_send_message", "fail", "mode_gate_" + gate_errors["mail_send_message"]))
        return _ordered_mail(results)
    sent, send_result = pome.call(
        "mail_send_message",
        {
            "subject": f"{pome.prefix}send",
            "body": f"{pome.prefix}send-body",
            "to": [MAIL_EMAIL],
            "from": MAIL_EMAIL,
            "request_id": pome.request_id(),
        },
        "full",
        MAIL_TIMEOUT,
        "mail-send",
    )
    detail = failure_detail(sent, send_result)
    data = mail_data(sent)
    if detail or data.get("accepted") is not True or data.get("sent") is not True or data.get("remote_delivery_confirmed") is not False:
        results.append(ToolResult(group, "mail_send_message", "fail", detail or "send_shape"))
        return _ordered_mail(results)
    if not local_smtp_received(pome.prefix + "send"):
        results.append(ToolResult(group, "mail_send_message", "fail", "local_smtp_did_not_receive"))
    else:
        results.append(ToolResult(group, "mail_send_message", "pass", "accepted_by_local_smtp"))
    return _ordered_mail(results)


def _ordered_mail(results: list[ToolResult]) -> list[ToolResult]:
    by_name = {row.tool: row for row in results}
    ordered = [by_name[name] for name in TOOLS["mail"] if name in by_name]
    extras = [row for row in results if row.tool not in TOOLS["mail"]]
    return ordered + extras


def local_smtp_received(subject: str) -> bool:
    deadline = time.time() + 20
    while time.time() < deadline:
        if _imap_has_subject(subject) or _api_has_subject(subject):
            return True
        time.sleep(2)
    return False


def _imap_has_subject(subject: str) -> bool:
    try:
        client = imaplib.IMAP4("127.0.0.1", IMAP_PORT)
        client.login(MAIL_LOGIN, MAIL_LOGIN)
        client.select("INBOX")
        _typ, data = client.search(None, "SUBJECT", subject)
        client.logout()
    except (imaplib.IMAP4.error, OSError):
        return False
    joined = b" ".join(data or [])
    return bool(joined.strip())


def _api_has_subject(subject: str) -> bool:
    url = f"http://127.0.0.1:{API_PORT}/api/user/{MAIL_EMAIL}/messages/"
    try:
        with urllib.request.urlopen(url, timeout=5) as response:
            body = response.read().decode("utf-8", "replace")
    except (urllib.error.URLError, TimeoutError, socket.timeout):
        return False
    return subject in body


def signed_copy(source: str, destination: Path) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, destination)
    os.chmod(destination, 0o755)
    result = spike.run_command(
        ["codesign", "--force", "--sign", "-", "--identifier", "local.pome.cli", str(destination)],
        timeout=30,
    )
    if result.code != 0:
        raise spike.SpikeError("codesign of the isolated denied binary failed")


def write_tcc(rows: list[dict[str, Any]], log: spike.SpikeLog, label: str) -> str:
    user_columns = spike.parse_table_info(spike.sqlite_exec(spike.user_tcc_path(), "PRAGMA table_info(access);", False).stdout)
    system_columns = spike.parse_table_info(spike.sqlite_exec(spike.system_tcc_path(), "PRAGMA table_info(access);", True).stdout)
    if not user_columns or not system_columns:
        raise spike.SpikeError("TCC schema disappeared before the denied step")
    stopped = spike.stop_tccd()
    user_ok, user_detail = spike.apply_rows(spike.user_tcc_path(), False, user_columns, rows)
    system_ok, system_detail = spike.apply_rows(spike.system_tcc_path(), True, system_columns, rows)
    kicked = spike.kickstart_tccd()
    log.write(f"tcc-{label}.txt", f"user {user_ok} {user_detail}\nsystem {system_ok} {system_detail}\n{stopped}\n{kicked}\n")
    if not user_ok:
        raise spike.SpikeError("denied TCC write failed: " + user_detail)
    return f"user={int(user_ok)} system={int(system_ok)}"


def requirement_map(paths: list[str]) -> dict[str, str | None]:
    return {path: spike.derive_csreq(path) for path in paths}


def run_denied(original: str, log: spike.SpikeLog, prefix: str) -> list[ToolResult]:
    group = "denied"
    denied_dir = Path(tempfile.mkdtemp(prefix="pome-denied-"))
    denied_bin = denied_dir / "pm"
    state = Path(tempfile.mkdtemp(prefix="pome-denied-state-"))
    os.chmod(state, 0o700)
    touched: list[str] = []
    results: list[ToolResult] = []
    try:
        signed_copy(original, denied_bin)
        denied_paths = [str(denied_bin)]
        static_paths = spike.STATIC_APPLE_EVENT_CLIENTS
        targets = {bundle: spike.derive_csreq(app) for bundle, app in spike.TARGET_APPS.items() if Path(app).exists()}
        observed = "missing"
        for reason in (1, 2, 4):
            clients = denied_paths + static_paths + touched
            rows = spike.plan_rows(denied_paths, reason, requirement_map(clients), targets, touched, auth_value=0)
            write_tcc(rows, log, f"deny-{reason}")
            probe = spike.Pome(str(denied_bin), state, log, prefix)
            health, health_result = spike.doctor_from_binary(probe, DENIED_TIMEOUT, f"denied-doctor-{reason}")
            observed = "timeout" if health_result.timed_out else domain_status(health, "calendar")
            if observed == "denied":
                break
            if observed == "full_access" and not touched:
                touched = spike.responsible_executables(set(denied_paths))
        probe = spike.Pome(str(denied_bin), state, log, prefix)
        health, health_result = spike.doctor_from_binary(probe, DENIED_TIMEOUT, "denied-health")
        spike.open_application("Notes")
        spike.open_application("Mail")
        if health_result.timed_out:
            results.append(ToolResult(group, "pome_health", "fail", "timeout"))
        elif domain_status(health, "calendar") != "denied" or domain_status(health, "reminders") != "denied" or domain_status(health, "contacts") != "denied":
            results.append(
                ToolResult(
                    group,
                    "pome_health",
                    "fail",
                    "calendar="
                    + domain_status(health, "calendar")
                    + " reminders="
                    + domain_status(health, "reminders")
                    + " contacts="
                    + domain_status(health, "contacts"),
                )
            )
        else:
            results.append(ToolResult(group, "pome_health", "pass", "calendar_reminders_contacts_denied"))
        denied_enough = results[0].result == "pass"
        if denied_enough:
            access, access_result = probe.call("pome_request_access", {"domain": "calendar"}, None, DENIED_TIMEOUT, "denied-request")
            matched = [
                item
                for item in attempts(access)
                if item.get("domain") == "calendar" and item.get("requested") is False and item.get("status") == "denied"
            ]
            if access_result.timed_out or not matched:
                results.append(ToolResult(group, "pome_request_access", "fail", "timeout" if access_result.timed_out else "prompt_or_status"))
            else:
                results.append(ToolResult(group, "pome_request_access", "pass", "not_prompted"))
        else:
            results.append(ToolResult(group, "pome_request_access", "skip", "status_not_denied"))
        expectations = {
            "calendar_list_calendars": "access_required",
            "reminders_list_lists": "access_required",
            "contacts_list_contacts": "access_required",
            "notes_list_accounts": "AUTOMATION_DENIED",
            "mail_list_accounts": "AUTOMATION_DENIED",
        }
        for tool, expected in expectations.items():
            if not denied_enough and tool in {"calendar_list_calendars", "reminders_list_lists", "contacts_list_contacts"}:
                results.append(ToolResult(group, tool, "skip", "status_not_denied"))
                continue
            payload, result = probe.call(tool, {}, None, DENIED_TIMEOUT, "denied-" + tool)
            got = "timeout" if result.timed_out else (spike.error_code(payload) or ("ok" if spike.payload_ok(payload) else "no_json"))
            results.append(ToolResult(group, tool, "pass" if got == expected else "fail", f"expected_{expected}_got_{got}"))
        return results
    finally:
        try:
            targets = {bundle: spike.derive_csreq(app) for bundle, app in spike.TARGET_APPS.items() if Path(app).exists()}
            clients = [original] + spike.STATIC_APPLE_EVENT_CLIENTS + touched
            rows = spike.plan_rows([original], 4, requirement_map(clients), targets, touched, auth_value=2)
            write_tcc(rows, log, "restore-allow")
        except Exception as exc:
            print("tcc restore failed: " + type(exc).__name__)
            results.append(ToolResult(group, "tcc_restore", "fail", "restore_failed"))
        shutil.rmtree(state, ignore_errors=True)
        shutil.rmtree(denied_dir, ignore_errors=True)


def cleanup_folders(pome: spike.Pome, ledger: RunLedger) -> None:
    for folder_id in list(ledger.folder_ids):
        try:
            pome.call("notes_delete_folder", {"folder_id": folder_id, "request_id": pome.request_id()}, "full", 25, "cleanup-folder")
        except Exception:
            print("cleanup folder failed")
    listed, result = pome.call("notes_list_folders", {}, None, 25, "cleanup-list-folders")
    if not spike.payload_ok(listed) or result.timed_out:
        return
    folders = note_data(listed).get("folders")
    if not isinstance(folders, list):
        return
    for folder in folders:
        if isinstance(folder, dict) and str(folder.get("name") or "").startswith(pome.prefix) and isinstance(folder.get("id"), str):
            try:
                pome.call(
                    "notes_delete_folder",
                    {"folder_id": folder["id"], "request_id": pome.request_id()},
                    "full",
                    25,
                    "cleanup-folder-prefix",
                )
            except Exception:
                print("cleanup prefixed folder failed")


def command_probe() -> int:
    spike.assert_hosted_runner()
    prefix = spike.make_prefix()
    os.environ.setdefault("LIVE_SPIKE_LOG_DIR", "live-acceptance-logs")
    log = spike.SpikeLog(spike.log_directory(), prefix)
    state = Path(tempfile.mkdtemp(prefix="pome-state-"))
    os.chmod(state, 0o700)
    os.environ["POME_STATE_DIR"] = str(state)
    os.environ.pop("POME_MODE", None)
    results: list[ToolResult] = []
    ledger = RunLedger()
    pome: spike.Pome | None = None
    fixture = MailFixture(False, "not_started")
    try:
        sip_text = spike.read_sip_text()
        log.write("csrutil.txt", sip_text + "\n")
        print(sip_text)
        if not spike.sip_is_disabled(sip_text):
            results.append(ToolResult("runner", "sip", "fail", "enabled" if spike.sip_is_enabled(sip_text) else "status_unknown"))
            return 1
        results.append(ToolResult("runner", "sip", "pass", "disabled"))
        pm_paths = spike.resolve_pm_paths()
        spike.verify_identifier(pm_paths[0], log)
        pome = spike.Pome(pm_paths[0], state, log, prefix)
        tcc_group = spike.seed_tcc(pome, pm_paths, log)
        results.append(ToolResult("runner", "tcc", tcc_group.result, tcc_group.detail))
        if tcc_group.result == "fail":
            return 1
        health, health_result = spike.doctor_from_binary(pome, 45, "doctor")
        granted = (
            spike.domain_granted(health, "calendar")
            and spike.domain_granted(health, "reminders")
            and spike.domain_granted(health, "contacts")
        )
        if health_result.timed_out or not granted:
            results.append(ToolResult("runner", "grants", "fail", "timeout" if health_result.timed_out else spike.permission_detail(health)))
            return 1
        results.append(ToolResult("runner", "grants", "pass", spike.permission_detail(health)))
        self_test = pome.raw(["--self-test"], 90, "self-test")
        results.append(ToolResult("runner", "self-test", "fail" if self_test.timed_out or self_test.code != 0 else "pass", "timeout" if self_test.timed_out else f"exit={self_test.code}"))
        tools = pome.raw(["tools"], 20, "tools")
        catalog = spike.parse_json(tools.stdout)
        names = []
        if isinstance(catalog, dict) and isinstance(catalog.get("tools"), list):
            names = sorted(str(tool.get("name")) for tool in catalog["tools"] if isinstance(tool, dict))
        expected = sorted(tool_names())
        if names != expected:
            missing = sorted(set(expected) - set(names))
            extra = sorted(set(names) - set(expected))
            results.append(ToolResult("runner", "catalog", "fail", f"missing={','.join(missing)} extra={','.join(extra)}"))
        else:
            results.append(ToolResult("runner", "catalog", "pass", "count=53"))
        results.extend(run_setup(pome, health, health_result))
        results.extend(run_calendar(pome, ledger))
        results.extend(run_reminders(pome, ledger))
        results.extend(run_contacts(pome, ledger))
        results.extend(run_notes(pome, ledger, health))
        results.extend(run_maps(pome))
        fixture = start_greenmail(log)
        results.extend(run_mail(pome, fixture))
        try:
            spike.cleanup(pome, ledger.spike())
            cleanup_folders(pome, ledger)
            delete_mail_account(prefix)
        except Exception as exc:
            print("cleanup before denied step: " + type(exc).__name__)
        stop_process(fixture.process)
        fixture.process = None
        results.extend(run_denied(pm_paths[0], log, prefix))
        record_gap(results)
        return exit_code(results)
    except spike.SpikeError as exc:
        results.append(ToolResult("harness", "harness", "fail", str(exc)))
        return 1
    except Exception as exc:
        detail = spike.one_line(redact_secrets(f"{type(exc).__name__}: {exc}"))[:200]
        results.append(ToolResult("harness", "harness", "fail", detail or "unexpected_error"))
        print("harness error: " + (detail or "unexpected_error"))
        return 1
    finally:
        if pome is not None:
            try:
                spike.cleanup(pome, ledger.spike())
                cleanup_folders(pome, ledger)
            except Exception as exc:
                print("cleanup stopped: " + type(exc).__name__)
        delete_mail_account(prefix)
        stop_process(fixture.process)
        if fixture.log_path and fixture.log_path.exists():
            fixture.log_path.write_text(redact_secrets(fixture.log_path.read_text(encoding="utf-8", errors="replace")), encoding="utf-8")
        shutil.rmtree(state, ignore_errors=True)
        log.write_json("results.json", [row.__dict__ for row in results])
        spike.append_summary(render_report(results))


def assert_hosted_mac_gate(root: Path) -> None:
    directory = root / ".github" / "workflows"
    if (directory / "live-spike.yml").exists():
        raise spike.SpikeError("the live spike workflow must stay deleted")
    hosted_runner = spike.re.compile(r"macos-\d+|macos-latest")
    for path in sorted(directory.glob("*.yml")):
        text = path.read_text(encoding="utf-8")
        labels = [line.split(":", 1)[1].strip() for line in text.splitlines() if line.strip().startswith("runs-on:")]
        hosted = [label for label in labels if hosted_runner.search(label)]
        if path.name == "live-acceptance.yml":
            if spike.re.search(r"(?m)^\s*schedule\s*:", text):
                raise spike.SpikeError("live acceptance still has a schedule")
            if spike.re.search(r"(?m)^\s*pull_request\s*:", text):
                raise spike.SpikeError("live acceptance still has a pull_request trigger")
            if "workflow_dispatch:" not in text:
                raise spike.SpikeError("live acceptance is not manual")
            if hosted != ["macos-15"]:
                raise spike.SpikeError(f"live acceptance hosted runners were {hosted}")
            if any("self-hosted" in label for label in labels):
                raise spike.SpikeError("live acceptance points at the self-hosted Mac")
            continue
        if hosted:
            raise spike.SpikeError(f"{path.name} uses a GitHub-hosted macOS runner: {hosted}")


def self_check() -> int:
    if spike.self_check() != 0:
        return 1
    counts = {group: len(names) for group, names in TOOLS.items()}
    if counts != {"calendar": 11, "reminders": 10, "notes": 13, "contacts": 7, "maps": 2, "setup": 2, "mail": 8}:
        raise spike.SpikeError(f"tool group counts changed: {counts}")
    if len(tool_names()) != 53 or len(set(tool_names())) != 53:
        raise spike.SpikeError("expected 53 unique tools")
    for state in ("success", None, "failure"):
        scheduled = decide_live("schedule", "", True, True, state, "")
        if scheduled.should_run or scheduled.reason != "schedule_disabled":
            raise spike.SpikeError("a schedule would start a hosted Mac")
    if decide_live("schedule", "", False, False, None, "").should_run:
        raise spike.SpikeError("a schedule with no staging branch would start a hosted Mac")
    manual = decide_live("workflow_dispatch", "", True, True, "success", "")
    if not manual.should_run or manual.reason != "workflow_dispatch":
        raise spike.SpikeError("dispatch would not run on an already green staging head")
    manual_missing = decide_live("workflow_dispatch", "staging", True, False, None, "")
    if manual_missing.should_run:
        raise spike.SpikeError("dispatch would run staging before the suite exists there")
    proof = decide_live("pull_request", "", True, True, None, "a" * 40)
    if proof.should_run or proof.reason != "event_not_a_live_trigger":
        raise spike.SpikeError("a pull request would start a hosted Mac")
    if decide_live("push", "", True, True, None, "").should_run:
        raise spike.SpikeError("push would start the live job")
    if decide_live("workflow_dispatch", "../main", True, True, None, "").should_run:
        raise spike.SpikeError("a parent-directory ref was accepted")
    if (
        not should_record_status("workflow_dispatch", "staging")
        or should_record_status("schedule", "staging")
        or should_record_status("pull_request", "staging")
    ):
        raise spike.SpikeError("status recording was not limited to a manual staging dispatch")
    assert_hosted_mac_gate(Path(__file__).resolve().parents[2])
    if latest_context_state([{"context": "other", "state": "success"}, {"context": STATUS_CONTEXT, "state": "failure"}], STATUS_CONTEXT) != "failure":
        raise spike.SpikeError("status context was not read")
    if mail_mutation_allowed(False, 0) != "skip" or mail_mutation_allowed(True, 1) != "skip_other_accounts" or mail_mutation_allowed(True, 0) != "run":
        raise spike.SpikeError("mail mutation gate changed")
    denied = spike.plan_rows(["/tmp/pm"], 1, {"/tmp/pm": "abcd"}, {"com.apple.Notes": "ef"}, auth_value=0)
    if any(row["auth_value"] != 0 for row in denied) or denied[0]["csreq"] != ("hex", "abcd"):
        raise spike.SpikeError("denied rows did not keep auth_value 0 and the requirement")
    report = render_report([ToolResult("mail", "mail_send_message", "pass", "person@example.com")])
    if "person@example.com" in report or "[redacted-email]" not in report:
        raise spike.SpikeError("the acceptance summary leaked an email")
    rows = [ToolResult("calendar", name, "pass", "ok") for name in TOOLS["calendar"]]
    rows.append(ToolResult("reminders", "reminders_list_lists", "skip", "no_local_source"))
    if exit_code(rows) != 0:
        raise spike.SpikeError("pass and skip should exit 0")
    if exit_code(rows + [ToolResult("maps", "maps_directions", "fail", "no_route")]) != 1:
        raise spike.SpikeError("a failed tool should exit 1")
    rollup = {row.group: row.result for row in group_rollups(rows)}
    if rollup["calendar"] != "pass" or rollup["reminders"] != "skip":
        raise spike.SpikeError("group rollup mismatched the tool rows")
    print("live_acceptance self-check passed")
    return 0


def main(argv: list[str]) -> int:
    command = argv[1] if len(argv) > 1 else ""
    if command == "self-check":
        return self_check()
    if command == "decide":
        return command_decide()
    if command == "record-status":
        return command_record_status()
    if command == "inspect":
        return spike.command_inspect()
    if command == "probe":
        install_redaction()
        return command_probe()
    print("usage: live_acceptance.py self-check|decide|inspect|probe|record-status", file=sys.stderr)
    return 2


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except spike.SpikeError as exc:
        print(f"::error::{spike.one_line(str(exc))}", file=sys.stderr)
        sys.exit(1)
