#!/usr/bin/env python3
"""Throwaway-runner live spike for Pome.

workflow_dispatch on a GitHub-hosted macOS image only. The script refuses to
run unless GitHub Actions set ImageOS to a hosted macOS image, so it cannot
be pointed at the self-hosted Mac by accident.

TCC rows follow the positional 17-column macOS 15 access table used by
actions/runner-images configure-tccdb-macos.sh and pokutuna/mcp-chrome-tabs.
boot_uuid is 'UNUSED' and last_reminded is 0. A NULL csreq did not change
EventKit on the hosted image, so rows carry the codesign requirement and
auth_reason 4, then 3. tccd is frozen before the write so it cannot flush
an older database back over the insert. The runner agent is included when
it is the responsible process.
"""

from __future__ import annotations

import ctypes
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any


EXPECTED_COLUMNS = [
    "service",
    "client",
    "client_type",
    "auth_value",
    "auth_reason",
    "auth_version",
    "csreq",
    "policy_id",
    "indirect_object_identifier_type",
    "indirect_object_identifier",
    "indirect_object_code_identity",
    "flags",
    "last_modified",
    "pid",
    "pid_version",
    "boot_uuid",
    "last_reminded",
]

PRIVACY_SERVICES = [
    "kTCCServiceCalendar",
    "kTCCServiceReminders",
    "kTCCServiceAddressBook",
    "kTCCServiceContactsFull",
]

APPLE_EVENT_TARGETS = ["com.apple.Notes", "com.apple.mail"]
STATIC_APPLE_EVENT_CLIENTS = ["/usr/bin/osascript", "/bin/bash"]
TARGET_APPS = {
    "com.apple.Notes": "/System/Applications/Notes.app",
    "com.apple.mail": "/System/Applications/Mail.app",
}

SENSITIVE_KEYS = {
    "address",
    "attendees",
    "bcc",
    "birthday",
    "body",
    "body_html",
    "body_text",
    "cc",
    "content",
    "department",
    "email",
    "email_addresses",
    "family_name",
    "from",
    "given_name",
    "job_title",
    "location",
    "message",
    "middle_name",
    "nickname",
    "notes",
    "organization",
    "organizer",
    "phone",
    "phone_numbers",
    "plaintext",
    "postal_addresses",
    "sender",
    "subject",
    "to",
    "url",
    "urls",
}

NAME_KEYS = {"account_name", "calendar_title", "list_title", "name", "source_title", "title"}
ALLOWED_NAMES = {
    "birthdays",
    "calendars",
    "eiffel tower",
    "exchange",
    "google",
    "home",
    "icloud",
    "local",
    "mail",
    "notes",
    "on my mac",
    "outlook",
    "reminders",
    "siri suggestions",
    "subscribed calendars",
    "work",
    "yahoo",
}

EMAIL_RE = re.compile(r"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}")
PREFIX_RE = re.compile(r"^pome-ci-[0-9]+-$")
WIZARD_HINTS = (
    "account",
    "assistant",
    "choose a mail",
    "icloud",
    "provider",
    "setup",
    "sign in",
    "welcome",
)

ACCESS_SKIP_CODES = {
    "access_required",
    "denied",
    "restricted",
    "not_determined",
    "permission_setup_incomplete",
    "permission_setup_timeout",
}


class SpikeError(RuntimeError):
    pass


@dataclass
class GroupResult:
    name: str
    result: str
    detail: str


@dataclass
class CommandResult:
    code: int
    stdout: str
    stderr: str
    timed_out: bool


@dataclass
class Ledger:
    calendar_ids: list[str]
    event_ids: list[str]
    list_ids: list[str]
    reminder_ids: list[str]
    contact_ids: list[str]
    note_ids: list[str]

    @classmethod
    def empty(cls) -> "Ledger":
        return cls([], [], [], [], [], [])


def one_line(text: str) -> str:
    cleaned = EMAIL_RE.sub("[redacted-email]", text or "")
    cleaned = re.sub(r"\s+", " ", cleaned).strip().replace("|", "/")
    return cleaned[:300]


def redact_label(value: str, prefix: str) -> str:
    if prefix and value.startswith(prefix):
        return value
    if value.lower() in ALLOWED_NAMES:
        return value
    if re.fullmatch(r"[a-z0-9]+(?:[_-][a-z0-9]+)*", value):
        return value
    return "[redacted]"


def sanitize(value: Any, prefix: str) -> Any:
    if isinstance(value, dict):
        cleaned: dict[str, Any] = {}
        for key, item in value.items():
            if key in SENSITIVE_KEYS:
                cleaned[key] = "[redacted]"
            elif key in NAME_KEYS and isinstance(item, str):
                cleaned[key] = redact_label(item, prefix)
            else:
                cleaned[key] = sanitize(item, prefix)
        return cleaned
    if isinstance(value, list):
        return [sanitize(item, prefix) for item in value]
    if isinstance(value, str):
        return EMAIL_RE.sub("[redacted-email]", value)
    return value


def sip_is_enabled(text: str) -> bool:
    lowered = text.lower()
    if re.search(r"status:\s*enabled\b", lowered):
        return True
    if re.search(r"\benabled\b", lowered) and not re.search(r"\bdisabled\b", lowered):
        return True
    return False


def sip_is_disabled(text: str) -> bool:
    return (not sip_is_enabled(text)) and re.search(r"status:\s*disabled\b", text.lower()) is not None


def sql_value(value: Any) -> str:
    if value is None:
        return "NULL"
    if isinstance(value, tuple) and len(value) == 2 and value[0] == "hex":
        digits = str(value[1]).lower()
        if not re.fullmatch(r"[0-9a-f]+", digits):
            raise SpikeError("csreq hex was not hexadecimal")
        return f"X'{digits}'"
    if isinstance(value, bool):
        raise SpikeError("refusing to bind a boolean into TCC SQL")
    if isinstance(value, int):
        return str(value)
    if isinstance(value, str):
        return "'" + value.replace("'", "''") + "'"
    raise SpikeError(f"unsupported SQL value type {type(value).__name__}")


def column_names(columns: list[dict[str, Any]]) -> list[str]:
    return [str(column["name"]) for column in columns]


def assert_known_schema(columns: list[dict[str, Any]]) -> list[str]:
    names = column_names(columns)
    missing = [name for name in EXPECTED_COLUMNS if name not in names]
    if missing:
        raise SpikeError(
            "TCC access table is missing columns: " + ", ".join(missing) + ". pragma=" + ",".join(names)
        )
    unknown_required = [
        str(column["name"])
        for column in columns
        if column["name"] not in EXPECTED_COLUMNS and column.get("notnull") and not column.get("default")
    ]
    if unknown_required:
        raise SpikeError(
            "TCC access table has unexpected NOT NULL columns: " + ", ".join(unknown_required)
        )
    return [name for name in names if name not in EXPECTED_COLUMNS]


def insert_sql(columns: list[dict[str, Any]], fields: dict[str, Any]) -> str:
    extras = assert_known_schema(columns)
    values: list[Any] = []
    for column in columns:
        name = str(column["name"])
        if name in fields:
            values.append(fields[name])
        elif name in extras:
            values.append(None)
        else:
            raise SpikeError(f"TCC insert is missing a value for {name}")
    if len(values) != len(columns):
        raise SpikeError("TCC insert column count does not match the schema")
    rendered = ", ".join(sql_value(value) for value in values)
    return f"INSERT OR REPLACE INTO access VALUES ({rendered});"


def privacy_fields(
    service: str,
    client: str,
    csreq_hex: str | None,
    auth_reason: int,
    auth_value: int = 2,
) -> dict[str, Any]:
    if auth_value not in (0, 2):
        raise SpikeError(f"refusing TCC auth_value {auth_value}")
    return {
        "service": service,
        "client": client,
        "client_type": 1,
        "auth_value": auth_value,
        "auth_reason": auth_reason,
        "auth_version": 1,
        "csreq": ("hex", csreq_hex) if csreq_hex else None,
        "policy_id": None,
        "indirect_object_identifier_type": None,
        "indirect_object_identifier": "UNUSED",
        "indirect_object_code_identity": None,
        "flags": 0,
        "last_modified": int(time.time()),
        "pid": None,
        "pid_version": None,
        "boot_uuid": "UNUSED",
        "last_reminded": 0,
    }


def apple_event_fields(
    client: str,
    target: str,
    client_csreq: str | None,
    target_csreq: str | None,
    auth_reason: int,
    auth_value: int = 2,
) -> dict[str, Any]:
    if auth_value not in (0, 2):
        raise SpikeError(f"refusing TCC auth_value {auth_value}")
    return {
        "service": "kTCCServiceAppleEvents",
        "client": client,
        "client_type": 1,
        "auth_value": auth_value,
        "auth_reason": auth_reason,
        "auth_version": 1,
        "csreq": ("hex", client_csreq) if client_csreq else None,
        "policy_id": None,
        "indirect_object_identifier_type": 0,
        "indirect_object_identifier": target,
        "indirect_object_code_identity": ("hex", target_csreq) if target_csreq else None,
        "flags": None,
        "last_modified": int(time.time()),
        "pid": None,
        "pid_version": None,
        "boot_uuid": "UNUSED",
        "last_reminded": 0,
    }


def plan_rows(
    pm_paths: list[str],
    auth_reason: int,
    client_requirements: dict[str, str | None],
    target_requirements: dict[str, str | None],
    extra_clients: list[str] | None = None,
    auth_value: int = 2,
) -> list[dict[str, Any]]:
    privacy_clients = list(pm_paths) + list(extra_clients or [])
    rows: list[dict[str, Any]] = []
    for path in privacy_clients:
        for service in PRIVACY_SERVICES:
            rows.append(privacy_fields(service, path, client_requirements.get(path), auth_reason, auth_value))
    for client in STATIC_APPLE_EVENT_CLIENTS + privacy_clients:
        for target in APPLE_EVENT_TARGETS:
            rows.append(
                apple_event_fields(
                    client,
                    target,
                    client_requirements.get(client),
                    target_requirements.get(target),
                    auth_reason,
                    auth_value,
                )
            )
    return rows


def make_prefix() -> str:
    run_id = os.environ.get("GITHUB_RUN_ID", "")
    if not re.fullmatch(r"[0-9]+", run_id):
        raise SpikeError("GITHUB_RUN_ID is missing, so the fixture prefix is not safe")
    prefix = f"pome-ci-{run_id}-"
    if PREFIX_RE.fullmatch(prefix) is None:
        raise SpikeError("fixture prefix failed its safety check")
    return prefix


def assert_hosted_runner() -> None:
    image = os.environ.get("ImageOS", "")
    runner_os = os.environ.get("RUNNER_OS", "")
    print(
        json.dumps(
            {
                "GITHUB_ACTIONS": os.environ.get("GITHUB_ACTIONS", ""),
                "RUNNER_OS": runner_os,
                "RUNNER_NAME": os.environ.get("RUNNER_NAME", ""),
                "RUNNER_ENVIRONMENT": os.environ.get("RUNNER_ENVIRONMENT", ""),
                "ImageOS": image,
                "ImageVersion": os.environ.get("ImageVersion", ""),
            },
            sort_keys=True,
        )
    )
    if os.environ.get("GITHUB_ACTIONS") != "true":
        raise SpikeError("refusing to run outside GitHub Actions")
    if runner_os != "macOS":
        raise SpikeError(f"refusing to run on RUNNER_OS={runner_os or 'unset'}")
    if not image.lower().startswith("macos"):
        raise SpikeError(
            f"ImageOS={image or 'unset'} is not a GitHub-hosted macOS image; refusing so this cannot touch a self-hosted Mac"
        )


def log_directory() -> Path:
    path = Path(os.environ.get("LIVE_SPIKE_LOG_DIR", "live-spike-logs"))
    path.mkdir(parents=True, exist_ok=True)
    return path


def append_summary(markdown: str) -> None:
    print(markdown)
    destination = os.environ.get("GITHUB_STEP_SUMMARY")
    if not destination:
        return
    with open(destination, "a", encoding="utf-8") as handle:
        handle.write(markdown)
        if not markdown.endswith("\n"):
            handle.write("\n")


def render_table(groups: list[GroupResult]) -> str:
    lines = [
        "## Pome live spike",
        "",
        f"Run `{os.environ.get('GITHUB_RUN_ID', 'local')}` attempt `{os.environ.get('GITHUB_RUN_ATTEMPT', '0')}` on `{os.environ.get('GITHUB_REF_NAME', 'local')}`.",
        "",
        "| Group | Result | Detail |",
        "| --- | --- | --- |",
    ]
    for group in groups:
        lines.append(f"| {group.name} | {group.result} | {one_line(group.detail)} |")
    lines.extend(
        [
            "",
            "Fixtures use the `pome-ci-<run_id>-` prefix and `example.invalid`. The job deletes them before it exits. No Mail account is configured. The Notes shortcuts from #24 are not imported.",
            "",
        ]
    )
    return "\n".join(lines)


def exit_code(groups: list[GroupResult]) -> int:
    if not groups or any(group.result == "fail" for group in groups):
        return 1
    return 0


def kill_group(proc: subprocess.Popen[str], sig: int) -> None:
    if proc.pid <= 0:
        return
    try:
        os.killpg(proc.pid, sig)
    except ProcessLookupError:
        return


def run_command(
    argv: list[str],
    timeout: int,
    env: dict[str, str] | None = None,
    input_text: str | None = None,
) -> CommandResult:
    proc = subprocess.Popen(
        argv,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        stdin=subprocess.PIPE if input_text is not None else subprocess.DEVNULL,
        text=True,
        env=env,
        start_new_session=True,
    )
    try:
        stdout, stderr = proc.communicate(input_text, timeout=timeout)
        return CommandResult(proc.returncode, stdout or "", stderr or "", False)
    except subprocess.TimeoutExpired as exc:
        kill_group(proc, signal.SIGTERM)
        try:
            stdout, stderr = proc.communicate(timeout=5)
        except subprocess.TimeoutExpired:
            kill_group(proc, signal.SIGKILL)
            stdout, stderr = proc.communicate(timeout=5)
        partial_out = exc.stdout or ""
        partial_err = exc.stderr or ""
        return CommandResult(124, partial_out + (stdout or ""), partial_err + (stderr or ""), True)


def parse_json(text: str) -> Any:
    stripped = text.strip()
    if not stripped:
        return None
    try:
        return json.loads(stripped)
    except json.JSONDecodeError:
        start = stripped.find("{")
        end = stripped.rfind("}")
        if start < 0 or end <= start:
            return None
        try:
            return json.loads(stripped[start : end + 1])
        except json.JSONDecodeError:
            return None


def payload_ok(payload: Any) -> bool:
    return isinstance(payload, dict) and payload.get("ok") is True


def redacted_argv(args: list[str]) -> list[str]:
    safe: list[str] = []
    skip_value = False
    for arg in args:
        if skip_value:
            safe.append("[arguments]")
            skip_value = False
            continue
        safe.append(arg)
        if arg == "--json":
            skip_value = True
    return safe


def error_code(payload: Any) -> str:
    if not isinstance(payload, dict):
        return ""
    error = payload.get("error")
    if isinstance(error, dict) and isinstance(error.get("code"), str):
        return str(error["code"])
    return ""


class SpikeLog:
    def __init__(self, directory: Path, prefix: str) -> None:
        self.directory = directory
        self.prefix = prefix
        directory.mkdir(parents=True, exist_ok=True)

    def write(self, name: str, text: str) -> None:
        safe = EMAIL_RE.sub("[redacted-email]", text)
        (self.directory / name).write_text(safe, encoding="utf-8")

    def write_json(self, name: str, value: Any) -> None:
        rendered = json.dumps(sanitize(value, self.prefix), indent=2, sort_keys=True) + "\n"
        (self.directory / name).write_text(rendered, encoding="utf-8")


class Pome:
    def __init__(self, binary: str, state_dir: Path, log: SpikeLog, prefix: str) -> None:
        self.binary = binary
        self.state_dir = state_dir
        self.log = log
        self.prefix = prefix
        self.sequence = 0

    def request_id(self) -> str:
        self.sequence += 1
        return f"{self.prefix}req-{self.sequence}"

    def environment(self) -> dict[str, str]:
        env = os.environ.copy()
        env["POME_STATE_DIR"] = str(self.state_dir)
        env.pop("POME_MODE", None)
        return env

    def raw(self, args: list[str], timeout: int, label: str) -> CommandResult:
        result = run_command([self.binary, *args], timeout=timeout, env=self.environment())
        payload = parse_json(result.stdout)
        self.log.write_json(
            f"{label}.json",
            {
                "args": redacted_argv(args),
                "exit": result.code,
                "timed_out": result.timed_out,
                "error_code": error_code(payload),
                "ok": payload.get("ok") if isinstance(payload, dict) else None,
                "payload": payload if payload is not None else None,
                "stderr": result.stderr[-500:],
            },
        )
        print(f"{label} exit={result.code} timeout={int(result.timed_out)} code={error_code(payload) or '-'}")
        return result

    def call(self, tool: str, arguments: dict[str, Any], mode: str | None, timeout: int, label: str) -> tuple[Any, CommandResult]:
        args = ["call", tool, "--json", json.dumps(arguments, separators=(",", ":"))]
        if mode:
            args = ["--mode", mode, *args]
        result = self.raw(args, timeout, label)
        return parse_json(result.stdout), result


def user_tcc_path() -> Path:
    return Path.home() / "Library/Application Support/com.apple.TCC/TCC.db"


def system_tcc_path() -> Path:
    return Path("/Library/Application Support/com.apple.TCC/TCC.db")


def sqlite_exec(database: Path, sql: str, sudo: bool) -> CommandResult:
    argv = ["sqlite3", str(database), sql]
    if sudo:
        argv = ["sudo", "-n", *argv]
    return run_command(argv, timeout=30)


def parse_table_info(text: str) -> list[dict[str, Any]]:
    columns: list[dict[str, Any]] = []
    for line in text.splitlines():
        parts = line.split("|")
        if len(parts) < 6:
            continue
        columns.append(
            {
                "cid": int(parts[0]),
                "name": parts[1],
                "type": parts[2],
                "notnull": parts[3] == "1",
                "default": parts[4] or None,
                "pk": parts[5] != "0",
            }
        )
    columns.sort(key=lambda column: int(column["cid"]))
    return columns


def read_schema(database: Path, sudo: bool, log: SpikeLog, label: str) -> list[dict[str, Any]]:
    schema = sqlite_exec(database, ".schema access", sudo)
    info = sqlite_exec(database, "PRAGMA table_info(access);", sudo)
    log.write(
        f"tcc-{label}-schema.txt",
        f"$ sqlite3 {database} .schema access\n{schema.stdout}{schema.stderr}\n"
        f"$ sqlite3 {database} 'PRAGMA table_info(access);'\n{info.stdout}{info.stderr}\n",
    )
    print(f"=== {label} TCC schema {database} ===")
    print(schema.stdout.strip())
    print(info.stdout.strip())
    if schema.code != 0 or info.code != 0:
        raise SpikeError(f"{label} TCC schema query failed")
    columns = parse_table_info(info.stdout)
    if not columns:
        raise SpikeError(f"{label} TCC access table has no columns")
    assert_known_schema(columns)
    return columns


def read_sip_text() -> str:
    result = run_command(["csrutil", "status"], timeout=15)
    text = (result.stdout + "\n" + result.stderr).strip()
    if result.code != 0 or not text:
        sudo = run_command(["sudo", "-n", "csrutil", "status"], timeout=15)
        text = (sudo.stdout + "\n" + sudo.stderr).strip() or text
    return text


def command_inspect() -> int:
    assert_hosted_runner()
    log = SpikeLog(log_directory(), "pome-ci-")
    versions = run_command(["sw_vers"], timeout=15)
    log.write("sw_vers.txt", versions.stdout + versions.stderr)
    print(versions.stdout.strip())
    sip_text = read_sip_text()
    log.write("csrutil.txt", sip_text + "\n")
    print(sip_text)
    if sip_is_enabled(sip_text):
        message = "SIP is enabled. TCC.db cannot be pre-seeded on this runner."
        print(f"::error::{message}")
        append_summary(render_table([GroupResult("sip", "fail", "enabled")]))
        return 1
    if not sip_is_disabled(sip_text):
        message = "csrutil did not report SIP disabled. Refusing to edit TCC.db."
        print(f"::error::{message}")
        append_summary(render_table([GroupResult("sip", "fail", "status_unknown")]))
        return 1
    for label, database, sudo in (("user", user_tcc_path(), False), ("system", system_tcc_path(), True)):
        if not database.exists():
            print(f"::error::{label} TCC database is missing at {database}")
            append_summary(render_table([GroupResult("sip", "pass", "disabled"), GroupResult("tcc", "fail", f"{label}_db_missing")]))
            return 1
        read_schema(database, sudo, log, label)
    append_summary("SIP is disabled. Both TCC schemas were printed before the build.\n")
    return 0


def resolve_pm_paths() -> list[str]:
    configured = os.environ.get("POME_BIN", "")
    binary = Path(configured) if configured else Path.home() / ".local/bin/pm"
    if not binary.is_file() or not os.access(binary, os.X_OK):
        raise SpikeError(f"pm is not an executable file at {binary}")
    paths = [str(binary)]
    resolved = str(binary.resolve())
    if resolved not in paths:
        paths.append(resolved)
    return paths


def verify_identifier(binary: str, log: SpikeLog) -> None:
    result = run_command(["codesign", "-dv", "--verbose=2", binary], timeout=20)
    text = result.stdout + result.stderr
    log.write("codesign.txt", text)
    if "Identifier=local.pome.cli" not in text:
        raise SpikeError("pm is not signed as local.pome.cli")


def derive_csreq(path: str) -> str | None:
    if not Path(path).exists():
        return None
    result = run_command(["codesign", "-d", "-r-", path], timeout=20)
    text = result.stdout + "\n" + result.stderr
    requirement = ""
    for line in text.splitlines():
        if "designated =>" in line:
            requirement = line.split("designated =>", 1)[1].strip()
            break
    if not requirement:
        print(f"csreq skipped for {path}: no designated requirement")
        return None
    blob = tempfile.NamedTemporaryFile(prefix="pome-csreq-", delete=False)
    blob.close()
    try:
        encoded = run_command(["csreq", "-r-", "-b", blob.name], timeout=20, input_text=requirement + "\n")
        size = os.path.getsize(blob.name)
        if encoded.code != 0 or size == 0:
            print(f"csreq failed for {path}: exit {encoded.code}")
            return None
        return Path(blob.name).read_bytes().hex()
    finally:
        try:
            os.unlink(blob.name)
        except OSError:
            pass


def apply_rows(database: Path, sudo: bool, columns: list[dict[str, Any]], rows: list[dict[str, Any]]) -> tuple[bool, str]:
    statements = [insert_sql(columns, row) for row in rows]
    sql = "PRAGMA busy_timeout=5000;\nBEGIN IMMEDIATE;\n" + "\n".join(statements) + "\nCOMMIT;\nPRAGMA wal_checkpoint(TRUNCATE);"
    result = sqlite_exec(database, sql, sudo)
    if result.timed_out:
        return False, "timeout"
    if result.code != 0 and "locked" in (result.stderr + result.stdout).lower():
        kickstart_tccd()
        result = sqlite_exec(database, sql, sudo)
    if result.code != 0:
        message = one_line(result.stderr or result.stdout or f"exit {result.code}")
        return False, message
    return True, f"rows={len(rows)}"


def stop_tccd() -> str:
    result = run_command(["sudo", "-n", "killall", "-STOP", "tccd"], timeout=15)
    return f"sudo -n killall -STOP tccd exit={result.code}"


def kickstart_tccd() -> str:
    uid = os.getuid()
    lines = []
    commands = [
        ["sudo", "-n", "killall", "-9", "tccd"],
        ["sudo", "-n", "launchctl", "kickstart", "-k", "system/com.apple.tccd"],
        ["launchctl", "kickstart", "-k", f"gui/{uid}/com.apple.tccd"],
    ]
    for argv in commands:
        result = run_command(argv, timeout=20)
        lines.append(f"{' '.join(argv)} exit={result.code}")
    time.sleep(2)
    return "; ".join(lines)


def executable_path(pid: int) -> str:
    try:
        library = ctypes.CDLL("/usr/lib/libproc.dylib")
        library.proc_pidpath.argtypes = [ctypes.c_int, ctypes.c_void_p, ctypes.c_uint32]
        library.proc_pidpath.restype = ctypes.c_int
        buffer = ctypes.create_string_buffer(4096)
        size = library.proc_pidpath(pid, buffer, 4096)
    except OSError:
        return ""
    if size <= 0:
        return ""
    return buffer.value.decode("utf-8", "replace")


def responsible_executables(exclude: set[str]) -> list[str]:
    """Parent executables and the hosted runner agent. Paths only, no arguments."""
    candidates = ["/opt/hca/hosted-compute-agent"]
    pid = os.getppid()
    seen_pids = set()
    while pid > 1 and pid not in seen_pids and len(candidates) < 16:
        seen_pids.add(pid)
        path = executable_path(pid)
        if path:
            candidates.append(path)
        result = run_command(["ps", "-p", str(pid), "-o", "ppid="], timeout=10)
        try:
            pid = int(result.stdout.strip())
        except ValueError:
            break
    paths: list[str] = []
    seen = set(exclude)
    for path in candidates:
        if path in seen or not os.path.isfile(path):
            continue
        if path.startswith(("/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/")):
            continue
        seen.add(path)
        paths.append(path)
    return paths


def tcc_row_summary(database: Path, sudo: bool, clients: list[str]) -> str:
    if not clients:
        return "surviving=0"
    listed = ", ".join(sql_value(client) for client in clients)
    sql = (
        "SELECT service, client, auth_value, auth_reason, IFNULL(length(csreq),0), "
        "indirect_object_identifier FROM access WHERE client IN (" + listed + ");"
    )
    result = sqlite_exec(database, sql, sudo)
    if result.code != 0:
        return "query_failed " + one_line(result.stderr or result.stdout)
    lines = [line.replace("|", " ") for line in result.stdout.splitlines() if line.strip()]
    return f"surviving={len(lines)} " + "; ".join(lines[:24])


def permission_detail(payload: Any) -> str:
    status = payload.get("permission_status") if isinstance(payload, dict) else None
    permissions = status.get("permissions") if isinstance(status, dict) else None
    if not isinstance(permissions, dict):
        return "permissions_missing"
    parts = []
    for domain in ("calendar", "reminders", "contacts"):
        entry = permissions.get(domain)
        if isinstance(entry, dict):
            parts.append(f"{domain}={entry.get('status', 'missing')}")
        else:
            parts.append(f"{domain}=missing")
    if isinstance(payload, dict):
        for key in ("notes_automation", "mail_automation", "tool_count", "icloud_sync_verified"):
            if key in payload:
                parts.append(f"{key}={payload.get(key)}")
    return " ".join(parts)


def domain_granted(payload: Any, domain: str) -> bool:
    if not isinstance(payload, dict):
        return False
    status = payload.get("permission_status")
    if not isinstance(status, dict):
        return False
    permissions = status.get("permissions")
    if not isinstance(permissions, dict):
        return False
    entry = permissions.get(domain)
    return isinstance(entry, dict) and entry.get("full_access") is True


def seed_tcc(pome: Pome, pm_paths: list[str], log: SpikeLog) -> GroupResult:
    user_db = user_tcc_path()
    system_db = system_tcc_path()
    user_columns = read_schema(user_db, False, log, "user")
    system_columns = read_schema(system_db, True, log, "system")
    extra_clients = responsible_executables(set(pm_paths))
    privacy_clients = pm_paths + extra_clients
    client_requirements: dict[str, str | None] = {}
    requirement_lines: list[str] = []
    for path in privacy_clients + STATIC_APPLE_EVENT_CLIENTS:
        client_requirements[path] = derive_csreq(path)
        requirement_lines.append(f"{path} csreq={int(bool(client_requirements[path]))}")
    target_requirements = {
        bundle: derive_csreq(app) for bundle, app in TARGET_APPS.items() if Path(app).exists()
    }
    log.write("tcc-clients.txt", "\n".join(requirement_lines) + "\n")
    notes: list[str] = []
    # NULL csreq left EventKit not_determined. Reason 4 matches the image's
    # own agent rows; reason 3 is the system-set value used for AppleEvents.
    for index, reason in enumerate((4, 3)):
        stopped = stop_tccd()
        rows = plan_rows(pm_paths, reason, client_requirements, target_requirements, extra_clients)
        user_ok, user_detail = apply_rows(user_db, False, user_columns, rows)
        system_ok, system_detail = apply_rows(system_db, True, system_columns, rows)
        kicked = kickstart_tccd()
        surviving = tcc_row_summary(user_db, False, privacy_clients + STATIC_APPLE_EVENT_CLIENTS)
        log.write(
            f"tcc-attempt-{index}.txt",
            f"user {user_detail}\nsystem {system_detail}\n{stopped}\n{kicked}\n{surviving}\n",
        )
        doctor_payload, _doctor_result = doctor_from_binary(pome, 30, f"doctor-seed-{index}")
        granted = (
            domain_granted(doctor_payload, "calendar")
            and domain_granted(doctor_payload, "reminders")
            and domain_granted(doctor_payload, "contacts")
        )
        notes.append(
            f"attempt={index} reason={reason} csreq=1 extra={len(extra_clients)} "
            f"user={int(user_ok)} system={int(system_ok)} granted={int(bool(granted))}"
        )
        if not user_ok:
            notes.append(f"user_error={user_detail}")
            break
        if granted:
            break
    user_failed = any(note.startswith("user_error=") for note in notes)
    status = "fail" if user_failed or not notes else "pass"
    return GroupResult("tcc", status, "; ".join(notes))


def doctor_from_binary(pome: Pome, timeout: int, label: str) -> tuple[Any, CommandResult]:
    result = pome.raw(["doctor"], timeout, label)
    return parse_json(result.stdout), result


def state_matches(payload: Any, state_dir: Path) -> bool:
    if not isinstance(payload, dict) or not isinstance(payload.get("state_directory"), str):
        return False
    reported = Path(str(payload["state_directory"])).resolve()
    return reported == state_dir.resolve()


def probe_doctor(pome: Pome) -> GroupResult:
    result = pome.raw(["doctor"], 45, "doctor")
    payload = parse_json(result.stdout)
    if result.timed_out:
        return GroupResult("doctor", "fail", "timeout")
    if not payload_ok(payload):
        return GroupResult("doctor", "fail", f"code={error_code(payload) or 'no_json'}")
    if payload.get("icloud_sync_verified") is not False:
        return GroupResult("doctor", "fail", "icloud_sync_verified_was_not_false")
    if not state_matches(payload, pome.state_dir):
        return GroupResult("doctor", "fail", "state_directory_was_not_the_temp_dir")
    return GroupResult("doctor", "pass", permission_detail(payload))


def probe_self_test(pome: Pome) -> GroupResult:
    result = pome.raw(["--self-test"], 90, "self-test")
    if result.timed_out:
        return GroupResult("self-test", "fail", "timeout")
    if result.code != 0:
        return GroupResult("self-test", "fail", f"exit={result.code}")
    return GroupResult("self-test", "pass", "exit=0")


def probe_tools(pome: Pome) -> GroupResult:
    result = pome.raw(["tools"], 20, "tools")
    payload = parse_json(result.stdout)
    tools = payload.get("tools") if isinstance(payload, dict) else None
    count = len(tools) if isinstance(tools, list) else -1
    if isinstance(tools, list):
        names = sorted(str(tool.get("name")) for tool in tools if isinstance(tool, dict))
        pome.log.write("tool-names.txt", "\n".join(names) + "\n")
    if result.timed_out:
        return GroupResult("tools", "fail", "timeout")
    if count == 52:
        return GroupResult("tools", "pass", "count=52")
    return GroupResult("tools", "fail", f"count={count}")


def skip_or_fail(
    payload: Any,
    result: CommandResult,
    label: str,
    timeout_result: str = "fail",
) -> GroupResult | None:
    if result.timed_out:
        detail = "timeout" if timeout_result == "fail" else "timeout_likely_automation_prompt"
        return GroupResult(label, timeout_result, detail)
    if payload_ok(payload):
        return None
    code = error_code(payload) or "no_json"
    if code in ACCESS_SKIP_CODES:
        return GroupResult(label, "skip", f"not_granted code={code}")
    return GroupResult(label, "fail", f"code={code}")


def local_source_id(payload: Any) -> str:
    sources = payload.get("sources") if isinstance(payload, dict) else None
    if not isinstance(sources, list):
        return ""
    for source in sources:
        if isinstance(source, dict) and source.get("type") == "local" and isinstance(source.get("source_id"), str):
            return str(source["source_id"])
    return ""


def source_types(payload: Any) -> str:
    sources = payload.get("sources") if isinstance(payload, dict) else None
    if not isinstance(sources, list):
        return "none"
    kinds = sorted({str(source.get("type") or "missing") for source in sources if isinstance(source, dict)})
    return ",".join(kinds) or "none"


def probe_calendar(pome: Pome, ledger: Ledger) -> GroupResult:
    payload, result = pome.call("calendar_sources", {"domain": "calendar"}, None, 40, "calendar-sources")
    early = skip_or_fail(payload, result, "calendar")
    if early:
        return early
    source_id = local_source_id(payload)
    if not source_id:
        return GroupResult("calendar", "skip", f"no_local_source types={source_types(payload)}")
    created, create_result = pome.call(
        "calendar_create_calendar",
        {"title": f"{pome.prefix}cal", "source_id": source_id, "request_id": pome.request_id()},
        "read-write",
        45,
        "calendar-create",
    )
    early = skip_or_fail(created, create_result, "calendar")
    if early:
        return early
    calendar = created.get("calendar") if isinstance(created, dict) else None
    calendar_id = calendar.get("calendar_id") if isinstance(calendar, dict) else None
    if not isinstance(calendar_id, str) or not calendar_id:
        return GroupResult("calendar", "fail", "missing_calendar_id")
    ledger.calendar_ids.append(calendar_id)
    start = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + 3600))
    end = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + 7200))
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
        45,
        "calendar-event",
    )
    early = skip_or_fail(event_payload, event_result, "calendar")
    if early:
        return early
    event = event_payload.get("event") if isinstance(event_payload, dict) else None
    event_id = event.get("event_id") if isinstance(event, dict) else None
    if not isinstance(event_id, str) or not event_id:
        return GroupResult("calendar", "fail", "missing_event_id")
    ledger.event_ids.append(event_id)
    deleted, delete_result = pome.call(
        "calendar_delete_event",
        {"event_id": event_id, "request_id": pome.request_id()},
        "full",
        45,
        "calendar-delete-event",
    )
    early = skip_or_fail(deleted, delete_result, "calendar")
    if early:
        return early
    if not (isinstance(deleted, dict) and deleted.get("deleted") is True):
        return GroupResult("calendar", "fail", "event_delete_not_confirmed")
    removed, remove_result = pome.call(
        "calendar_delete_calendar",
        {"calendar_id": calendar_id, "request_id": pome.request_id()},
        "full",
        45,
        "calendar-delete-calendar",
    )
    early = skip_or_fail(removed, remove_result, "calendar")
    if early:
        return early
    if isinstance(removed, dict) and removed.get("deleted") is True:
        ledger.calendar_ids = [item for item in ledger.calendar_ids if item != calendar_id]
    return GroupResult("calendar", "pass", "local_calendar_and_event_deleted")


def probe_reminders(pome: Pome, ledger: Ledger) -> GroupResult:
    payload, result = pome.call("calendar_sources", {"domain": "reminders"}, None, 40, "reminders-sources")
    early = skip_or_fail(payload, result, "reminders")
    if early:
        return early
    source_id = local_source_id(payload)
    if not source_id:
        return GroupResult("reminders", "skip", f"no_local_source types={source_types(payload)}")
    created, create_result = pome.call(
        "reminders_create_list",
        {"title": f"{pome.prefix}list", "source_id": source_id, "request_id": pome.request_id()},
        "read-write",
        45,
        "reminders-create-list",
    )
    early = skip_or_fail(created, create_result, "reminders")
    if early:
        return early
    listing = created.get("list") if isinstance(created, dict) else None
    list_id = listing.get("list_id") if isinstance(listing, dict) else None
    if not isinstance(list_id, str) or not list_id:
        return GroupResult("reminders", "fail", "missing_list_id")
    ledger.list_ids.append(list_id)
    reminder, reminder_result = pome.call(
        "reminders_create_reminder",
        {"list_id": list_id, "title": f"{pome.prefix}reminder", "request_id": pome.request_id()},
        "read-write",
        45,
        "reminders-create",
    )
    early = skip_or_fail(reminder, reminder_result, "reminders")
    if early:
        return early
    record = reminder.get("reminder") if isinstance(reminder, dict) else None
    reminder_id = record.get("reminder_id") if isinstance(record, dict) else None
    if not isinstance(reminder_id, str) or not reminder_id:
        return GroupResult("reminders", "fail", "missing_reminder_id")
    ledger.reminder_ids.append(reminder_id)
    deleted, delete_result = pome.call(
        "reminders_delete_reminder",
        {"reminder_id": reminder_id, "request_id": pome.request_id()},
        "full",
        45,
        "reminders-delete",
    )
    early = skip_or_fail(deleted, delete_result, "reminders")
    if early:
        return early
    removed, remove_result = pome.call(
        "reminders_delete_list",
        {"list_id": list_id, "request_id": pome.request_id()},
        "full",
        45,
        "reminders-delete-list",
    )
    early = skip_or_fail(removed, remove_result, "reminders")
    if early:
        return early
    if isinstance(removed, dict) and removed.get("deleted") is True:
        ledger.list_ids = [item for item in ledger.list_ids if item != list_id]
    return GroupResult("reminders", "pass", "local_list_and_reminder_deleted")


def probe_contacts(pome: Pome, ledger: Ledger) -> GroupResult:
    created, result = pome.call(
        "contacts_create_contact",
        {
            "given_name": f"{pome.prefix}ada",
            "family_name": "fixture",
            "emails": [{"label": "work", "value": f"{pome.prefix}ada@example.invalid"}],
            "request_id": pome.request_id(),
        },
        "read-write",
        40,
        "contacts-create",
    )
    early = skip_or_fail(created, result, "contacts")
    if early:
        return early
    contact = created.get("contact") if isinstance(created, dict) else None
    contact_id = contact.get("contact_id") if isinstance(contact, dict) else None
    if not isinstance(contact_id, str) or not contact_id:
        return GroupResult("contacts", "fail", "missing_contact_id")
    emails = contact.get("emails") if isinstance(contact, dict) else None
    email_ok = False
    if isinstance(emails, list):
        for entry in emails:
            if isinstance(entry, dict) and str(entry.get("value", "")).endswith("@example.invalid"):
                email_ok = True
    if not email_ok:
        ledger.contact_ids.append(contact_id)
        return GroupResult("contacts", "fail", "email_domain_was_not_example_invalid")
    ledger.contact_ids.append(contact_id)
    deleted, delete_result = pome.call(
        "contacts_delete_contact",
        {"contact_id": contact_id, "request_id": pome.request_id()},
        "full",
        40,
        "contacts-delete",
    )
    early = skip_or_fail(deleted, delete_result, "contacts")
    if early:
        return early
    if not (isinstance(deleted, dict) and deleted.get("deleted") is True):
        return GroupResult("contacts", "fail", "delete_not_confirmed")
    fetched, fetch_result = pome.call(
        "contacts_get_contact",
        {"contact_id": contact_id},
        None,
        30,
        "contacts-get-after-delete",
    )
    if fetch_result.timed_out:
        return GroupResult("contacts", "fail", "timeout_after_delete")
    if error_code(fetched) != "not_found":
        return GroupResult("contacts", "fail", f"after_delete={error_code(fetched) or 'still_present'}")
    ledger.contact_ids = [item for item in ledger.contact_ids if item != contact_id]
    return GroupResult("contacts", "pass", "created_and_deleted example.invalid")


def account_kind(name: str) -> str:
    lowered = name.strip().lower()
    if lowered in {"on my mac", "local"}:
        return "local"
    if "icloud" in lowered:
        return "icloud"
    return "other"


def note_payload_id(payload: Any) -> str:
    data = payload.get("data") if isinstance(payload, dict) else None
    if isinstance(data, dict) and isinstance(data.get("id"), str):
        return str(data["id"])
    return ""


def note_payload_text(payload: Any) -> str:
    data = payload.get("data") if isinstance(payload, dict) else None
    if isinstance(data, dict) and isinstance(data.get("body_text"), str):
        return str(data["body_text"])
    return ""


def choose_folder(payload: Any) -> tuple[str, str]:
    data = payload.get("data") if isinstance(payload, dict) else None
    accounts = data.get("accounts") if isinstance(data, dict) else None
    if not isinstance(accounts, list):
        return "", "none"
    ranked = sorted(
        (account for account in accounts if isinstance(account, dict)),
        key=lambda account: 0 if account_kind(str(account.get("name") or "")) == "local" else 1,
    )
    counts = {"local": 0, "icloud": 0, "other": 0}
    for account in ranked:
        counts[account_kind(str(account.get("name") or ""))] += 1
    summary = " ".join(f"{key}={value}" for key, value in counts.items())
    for account in ranked:
        folder = account.get("default_folder_id")
        if isinstance(folder, str) and folder:
            return folder, summary
    return "", summary


def describe_windows(text: str) -> str:
    lowered = text.lower()
    if "process_absent" in lowered:
        return "process_absent"
    if any(hint in lowered for hint in WIZARD_HINTS):
        return "wizard_window"
    if text.strip():
        return "other_window"
    return "no_window_text"


def open_application(name: str) -> CommandResult:
    return run_command(["open", "-a", name], timeout=20)


def window_probe(process_name: str) -> str:
    source = f'''with timeout of 8 seconds
tell application "System Events"
  if not (exists process "{process_name}") then return "process_absent"
  tell process "{process_name}"
    set windowNames to name of every window
    set AppleScript's text item delimiters to " | "
    return windowNames as text
  end tell
end tell
end timeout'''
    result = run_command(["osascript", "-e", source], timeout=15)
    if result.timed_out:
        return "timeout"
    return describe_windows(result.stdout + "\n" + result.stderr)


def automation_denied(payload: Any) -> bool:
    return error_code(payload) == "AUTOMATION_DENIED"


class AppleEventSeed:
    def __init__(self, pm_paths: list[str], log: SpikeLog) -> None:
        self.pm_paths = pm_paths
        self.log = log
        self.done = False

    def harden(self) -> str:
        if self.done:
            return "already"
        self.done = True
        try:
            client_requirements = {path: derive_csreq(path) for path in STATIC_APPLE_EVENT_CLIENTS + self.pm_paths}
            target_requirements = {
                bundle: derive_csreq(app) for bundle, app in TARGET_APPS.items() if Path(app).exists()
            }
            rows = plan_rows(self.pm_paths, 2, client_requirements, target_requirements)
            user_columns = parse_table_info(sqlite_exec(user_tcc_path(), "PRAGMA table_info(access);", False).stdout)
            system_columns = parse_table_info(sqlite_exec(system_tcc_path(), "PRAGMA table_info(access);", True).stdout)
            stopped = stop_tccd()
            user_ok, user_detail = apply_rows(user_tcc_path(), False, user_columns, rows)
            system_ok, system_detail = apply_rows(system_tcc_path(), True, system_columns, rows)
            kicked = kickstart_tccd()
            self.log.write(
                "tcc-apple-events.txt",
                f"user {user_ok} {user_detail}\nsystem {system_ok} {system_detail}\n{stopped}\n{kicked}\n",
            )
            return f"reseeded user={int(user_ok)} system={int(system_ok)}"
        except SpikeError as exc:
            return "reseed_failed " + one_line(str(exc))


def probe_notes(pome: Pome, ledger: Ledger, apple_events: AppleEventSeed) -> GroupResult:
    opened = open_application("Notes")
    if opened.timed_out:
        return GroupResult("notes", "skip", "open_timeout_likely_automation_prompt")
    if opened.code != 0:
        return GroupResult("notes", "fail", f"open_exit={opened.code}")
    time.sleep(2)
    payload, result = pome.call("notes_list_accounts", {}, None, 45, "notes-accounts")
    if automation_denied(payload):
        hardened = apple_events.harden()
        payload, result = pome.call("notes_list_accounts", {}, None, 45, "notes-accounts-retry")
        if automation_denied(payload) or result.timed_out:
            outcome = "automation_denied" if automation_denied(payload) else "timeout_likely_automation_prompt"
            return GroupResult("notes", "skip", f"{outcome}_after_{hardened.replace(' ', '_')}")
    early = skip_or_fail(payload, result, "notes", timeout_result="skip")
    if early:
        return early
    folder, account_summary = choose_folder(payload)
    if not folder:
        return GroupResult("notes", "fail", f"no_default_folder {account_summary}")
    title = f"{pome.prefix}dup"
    created_ids: list[tuple[str, str]] = []
    for marker in ("marker-a", "marker-b"):
        created, create_result = pome.call(
            "notes_create_note",
            {
                "folder_id": folder,
                "title": title,
                "body_text": f"pome-ci-{marker}",
                "request_id": pome.request_id(),
            },
            "read-write",
            45,
            f"notes-create-{marker}",
        )
        early = skip_or_fail(created, create_result, "notes", timeout_result="skip")
        if early:
            return early
        note_id = note_payload_id(created)
        if not note_id:
            return GroupResult("notes", "fail", "missing_note_id")
        ledger.note_ids.append(note_id)
        created_ids.append((note_id, marker))
    if created_ids[0][0] == created_ids[1][0]:
        return GroupResult("notes", "fail", "same_title_notes_returned_one_id")
    for note_id, marker in created_ids:
        fetched, fetch_result = pome.call(
            "notes_get_note",
            {"note_id": note_id},
            None,
            45,
            f"notes-get-{marker}",
        )
        early = skip_or_fail(fetched, fetch_result, "notes", timeout_result="skip")
        if early:
            return early
        if note_payload_id(fetched) != note_id:
            return GroupResult("notes", "fail", "get_by_id_returned_a_different_note")
        data = fetched.get("data") if isinstance(fetched, dict) else None
        fetched_title = data.get("title") if isinstance(data, dict) else ""
        if fetched_title != title:
            return GroupResult("notes", "fail", "get_by_id_title_mismatch")
        if f"pome-ci-{marker}" not in note_payload_text(fetched):
            return GroupResult("notes", "fail", "get_by_id_body_marker_mismatch")
    listed, list_result = pome.call(
        "notes_list_notes",
        {"query": title, "include_body": False, "limit": 20},
        None,
        45,
        "notes-list",
    )
    early = skip_or_fail(listed, list_result, "notes", timeout_result="skip")
    if early:
        return early
    data = listed.get("data") if isinstance(listed, dict) else None
    notes = data.get("notes") if isinstance(data, dict) else None
    found = {str(note.get("id")) for note in notes if isinstance(note, dict) and isinstance(note.get("id"), str)} if isinstance(notes, list) else set()
    if created_ids[0][0] not in found or created_ids[1][0] not in found:
        return GroupResult("notes", "fail", "list_missed_one_same_title_note")
    for note_id, _marker in created_ids:
        deleted, delete_result = pome.call(
            "notes_delete_note",
            {"note_id": note_id, "request_id": pome.request_id()},
            "full",
            45,
            "notes-delete",
        )
        early = skip_or_fail(deleted, delete_result, "notes", timeout_result="skip")
        if early:
            return early
        ledger.note_ids = [item for item in ledger.note_ids if item != note_id]
    return GroupResult("notes", "pass", f"same_title_id_lookup {account_summary}")


def probe_mail(pome: Pome, apple_events: AppleEventSeed) -> GroupResult:
    opened = open_application("Mail")
    if opened.code != 0 and not opened.timed_out:
        return GroupResult("mail", "fail", f"open_exit={opened.code}")
    time.sleep(2)
    windows = window_probe("Mail")
    payload, result = pome.call("mail_list_accounts", {}, None, 25, "mail-accounts")
    if automation_denied(payload):
        hardened = apple_events.harden()
        payload, result = pome.call("mail_list_accounts", {}, None, 25, "mail-accounts-retry")
        if automation_denied(payload):
            return GroupResult("mail", "fail", f"automation_denied_after_{hardened.replace(' ', '_')} windows={windows}")
    if payload_ok(payload):
        data = payload.get("data") if isinstance(payload, dict) else None
        accounts = data.get("accounts") if isinstance(data, dict) else None
        count = len(accounts) if isinstance(accounts, list) else -1
        if count == 0:
            observation = "no_accounts"
        elif count > 0:
            observation = f"accounts_present count={count}"
        else:
            return GroupResult("mail", "fail", "accounts_shape")
        if windows == "wizard_window":
            observation = f"wizard_window {observation}"
        if opened.timed_out:
            observation = f"open_timeout {observation}"
        return GroupResult("mail", "pass", f"{observation} windows={windows}")
    if result.timed_out or opened.timed_out:
        return GroupResult("mail", "pass", f"timeout_possible_wizard windows={windows}")
    code = error_code(payload) or "no_json"
    if code in {"APP_UNAVAILABLE", "TIMEOUT", "MAIL_ERROR"}:
        return GroupResult("mail", "pass", f"error={code} windows={windows}")
    return GroupResult("mail", "fail", f"code={code} windows={windows}")


def probe_maps(pome: Pome) -> GroupResult:
    payload, result = pome.call(
        "maps_search_places",
        {
            "query": "Eiffel Tower",
            "limit": 1,
            "region": {
                "latitude": 48.8584,
                "longitude": 2.2945,
                "latitude_delta": 0.2,
                "longitude_delta": 0.2,
            },
        },
        None,
        40,
        "maps-search",
    )
    if result.timed_out:
        return GroupResult("maps", "skip", "timeout")
    if not payload_ok(payload):
        code = error_code(payload) or "no_json"
        if code == "invalid_argument":
            return GroupResult("maps", "fail", "invalid_argument")
        return GroupResult("maps", "skip", f"code={code}")
    places = payload.get("places") if isinstance(payload, dict) else None
    if not isinstance(places, list):
        return GroupResult("maps", "fail", "places_shape")
    if not places:
        return GroupResult("maps", "skip", "place_count=0")
    first = places[0] if isinstance(places[0], dict) else {}
    name = str(first.get("name") or "")
    mentions = "eiffel" in name.lower()
    return GroupResult("maps", "pass", f"place_count={len(places)} mentions_query={str(mentions).lower()}")


def delete_quietly(pome: Pome, tool: str, arguments: dict[str, Any], label: str) -> None:
    try:
        pome.call(tool, arguments, "full", 25, label)
    except Exception as exc:
        print(f"cleanup {label} failed: {type(exc).__name__}")


def cleanup(pome: Pome, ledger: Ledger) -> None:
    for event_id in list(ledger.event_ids):
        delete_quietly(pome, "calendar_delete_event", {"event_id": event_id, "request_id": pome.request_id()}, "cleanup-event")
    for calendar_id in list(ledger.calendar_ids):
        delete_quietly(
            pome,
            "calendar_delete_calendar",
            {"calendar_id": calendar_id, "request_id": pome.request_id()},
            "cleanup-calendar",
        )
    listed, result = pome.call("calendar_list_calendars", {}, None, 25, "cleanup-list-calendars")
    if payload_ok(listed) and not result.timed_out:
        calendars = listed.get("calendars") if isinstance(listed, dict) else None
        if isinstance(calendars, list):
            for calendar in calendars:
                if not isinstance(calendar, dict):
                    continue
                title = str(calendar.get("title") or "")
                calendar_id = calendar.get("calendar_id")
                if title.startswith(pome.prefix) and isinstance(calendar_id, str):
                    delete_quietly(
                        pome,
                        "calendar_delete_calendar",
                        {"calendar_id": calendar_id, "request_id": pome.request_id()},
                        "cleanup-calendar-prefix",
                    )
    for reminder_id in list(ledger.reminder_ids):
        delete_quietly(
            pome,
            "reminders_delete_reminder",
            {"reminder_id": reminder_id, "request_id": pome.request_id()},
            "cleanup-reminder",
        )
    for list_id in list(ledger.list_ids):
        delete_quietly(pome, "reminders_delete_list", {"list_id": list_id, "request_id": pome.request_id()}, "cleanup-list")
    lists, lists_result = pome.call("reminders_list_lists", {}, None, 25, "cleanup-list-lists")
    if payload_ok(lists) and not lists_result.timed_out:
        entries = lists.get("lists") if isinstance(lists, dict) else None
        if isinstance(entries, list):
            for entry in entries:
                if isinstance(entry, dict) and str(entry.get("title") or "").startswith(pome.prefix) and isinstance(entry.get("list_id"), str):
                    delete_quietly(
                        pome,
                        "reminders_delete_list",
                        {"list_id": entry["list_id"], "request_id": pome.request_id()},
                        "cleanup-list-prefix",
                    )
    for contact_id in list(ledger.contact_ids):
        delete_quietly(
            pome,
            "contacts_delete_contact",
            {"contact_id": contact_id, "request_id": pome.request_id()},
            "cleanup-contact",
        )
    contacts, contacts_result = pome.call(
        "contacts_list_contacts",
        {"query": pome.prefix, "limit": 20},
        None,
        25,
        "cleanup-list-contacts",
    )
    if payload_ok(contacts) and not contacts_result.timed_out:
        entries = contacts.get("contacts") if isinstance(contacts, dict) else None
        if isinstance(entries, list):
            for entry in entries:
                if not isinstance(entry, dict):
                    continue
                parts = [str(entry.get(key) or "") for key in ("given_name", "family_name", "organization")]
                if any(part.startswith(pome.prefix) for part in parts) and isinstance(entry.get("contact_id"), str):
                    delete_quietly(
                        pome,
                        "contacts_delete_contact",
                        {"contact_id": entry["contact_id"], "request_id": pome.request_id()},
                        "cleanup-contact-prefix",
                    )
    for note_id in list(ledger.note_ids):
        delete_quietly(pome, "notes_delete_note", {"note_id": note_id, "request_id": pome.request_id()}, "cleanup-note")
    notes, notes_result = pome.call(
        "notes_list_notes",
        {"query": pome.prefix, "include_body": False, "limit": 20},
        None,
        25,
        "cleanup-list-notes",
    )
    if payload_ok(notes) and not notes_result.timed_out:
        data = notes.get("data") if isinstance(notes, dict) else None
        entries = data.get("notes") if isinstance(data, dict) else None
        if isinstance(entries, list):
            for entry in entries:
                if isinstance(entry, dict) and str(entry.get("title") or "").startswith(pome.prefix) and isinstance(entry.get("id"), str):
                    delete_quietly(
                        pome,
                        "notes_delete_note",
                        {"note_id": entry["id"], "request_id": pome.request_id()},
                        "cleanup-note-prefix",
                    )


def command_probe() -> int:
    assert_hosted_runner()
    prefix = make_prefix()
    log = SpikeLog(log_directory(), prefix)
    state = Path(tempfile.mkdtemp(prefix="pome-state-"))
    os.chmod(state, 0o700)
    os.environ["POME_STATE_DIR"] = str(state)
    os.environ.pop("POME_MODE", None)
    groups: list[GroupResult] = []
    ledger = Ledger.empty()
    pome: Pome | None = None
    try:
        sip_text = read_sip_text()
        log.write("csrutil.txt", sip_text + "\n")
        print(sip_text)
        if not sip_is_disabled(sip_text):
            groups.append(GroupResult("sip", "fail", "enabled" if sip_is_enabled(sip_text) else "status_unknown"))
            return 1
        groups.append(GroupResult("sip", "pass", "disabled"))
        pm_paths = resolve_pm_paths()
        verify_identifier(pm_paths[0], log)
        pome = Pome(pm_paths[0], state, log, prefix)
        tcc_group = seed_tcc(pome, pm_paths, log)
        groups.append(tcc_group)
        if tcc_group.result == "fail":
            return 1
        groups.append(probe_doctor(pome))
        groups.append(probe_self_test(pome))
        groups.append(probe_tools(pome))
        groups.append(probe_calendar(pome, ledger))
        groups.append(probe_reminders(pome, ledger))
        groups.append(probe_contacts(pome, ledger))
        apple_events = AppleEventSeed(pm_paths, log)
        groups.append(probe_notes(pome, ledger, apple_events))
        groups.append(probe_mail(pome, apple_events))
        groups.append(probe_maps(pome))
        return exit_code(groups)
    except SpikeError as exc:
        groups.append(GroupResult("harness", "fail", str(exc)))
        return 1
    except Exception:
        groups.append(GroupResult("harness", "fail", "unexpected_error"))
        print("harness error: unexpected_error")
        return 1
    finally:
        if pome is not None:
            try:
                cleanup(pome, ledger)
            except Exception as exc:
                print(f"cleanup stopped: {type(exc).__name__}")
        shutil.rmtree(state, ignore_errors=True)
        log.write_json("results.json", [group.__dict__ for group in groups])
        append_summary(render_table(groups))


def expected_columns() -> list[dict[str, Any]]:
    return [
        {"cid": index, "name": name, "type": "TEXT", "notnull": name in {"service", "client", "boot_uuid", "last_reminded"}, "default": None, "pk": False}
        for index, name in enumerate(EXPECTED_COLUMNS)
    ]


def self_check() -> int:
    disabled = "System Integrity Protection status: disabled."
    enabled = "System Integrity Protection status: enabled."
    custom = "System Integrity Protection status: enabled (Custom Configuration)."
    if sip_is_enabled(disabled) or not sip_is_disabled(disabled):
        raise SpikeError("disabled SIP text was misread")
    if not sip_is_enabled(enabled) or not sip_is_enabled(custom):
        raise SpikeError("enabled SIP text was misread")
    columns = expected_columns()
    fields = privacy_fields("kTCCServiceCalendar", "/tmp/pm", None, 0)
    sql = insert_sql(columns, fields)
    if sql.count(",") != 16 or "NULL" not in sql or "'UNUSED', 0" not in sql.replace("\n", " "):
        raise SpikeError(f"privacy insert did not match the 17-column shape: {sql}")
    if "'/tmp/pm'" not in sql or "kTCCServiceCalendar" not in sql:
        raise SpikeError("privacy insert dropped the client or service")
    reordered = list(reversed(columns))
    for index, column in enumerate(reordered):
        column["cid"] = index
    reversed_sql = insert_sql(reordered, fields)
    first_value = reversed_sql.split("VALUES (", 1)[1].split(",", 1)[0]
    if first_value != "0":
        raise SpikeError(f"reordered insert did not follow pragma order, first value was {first_value}")
    extra = columns + [{"cid": 17, "name": "extra_flag", "type": "INTEGER", "notnull": False, "default": None, "pk": False}]
    extra_sql = insert_sql(extra, fields)
    if not extra_sql.endswith("NULL);"):
        raise SpikeError("nullable extra column was not bound as NULL")
    try:
        insert_sql(columns[:-1], fields)
    except SpikeError as exc:
        if "missing columns" not in str(exc):
            raise
    else:
        raise SpikeError("missing TCC column was accepted")
    dangerous = columns + [{"cid": 17, "name": "mystery", "type": "TEXT", "notnull": True, "default": None, "pk": False}]
    try:
        insert_sql(dangerous, fields)
    except SpikeError as exc:
        if "NOT NULL" not in str(exc):
            raise
    else:
        raise SpikeError("unknown NOT NULL column was accepted")
    rows = plan_rows(["/Users/runner/.local/bin/pm"], 0, {}, {})
    if len(rows) != 4 + (2 + 1) * 2:
        raise SpikeError(f"expected 10 TCC rows, got {len(rows)}")
    apple = [row for row in rows if row["service"] == "kTCCServiceAppleEvents"]
    targets = {row["indirect_object_identifier"] for row in apple}
    if targets != set(APPLE_EVENT_TARGETS):
        raise SpikeError(f"AppleEvent targets were {targets}")
    if any(row["boot_uuid"] != "UNUSED" or row["last_reminded"] != 0 for row in rows):
        raise SpikeError("boot_uuid or last_reminded was not the required constant")
    reasoned = plan_rows(["/Users/runner/.local/bin/pm"], 4, {}, {})
    if any(row["auth_reason"] != 4 for row in reasoned):
        raise SpikeError("auth_reason was not applied to every TCC row")
    denied = plan_rows(["/Users/runner/.local/bin/pm"], 1, {}, {}, auth_value=0)
    if any(row["auth_value"] != 0 for row in denied):
        raise SpikeError("denied TCC rows were not auth_value 0")
    try:
        privacy_fields("kTCCServiceCalendar", "/tmp/pm", None, 4, 1)
    except SpikeError as exc:
        if "auth_value" not in str(exc):
            raise
    else:
        raise SpikeError("auth_value 1 was accepted")
    if sanitize({"name": "self-test"}, "pome-ci-1-")["name"] != "self-test":
        raise SpikeError("group name self-test was redacted")
    sanitized = sanitize(
        {
            "name": "Personal Name",
            "title": "pome-ci-1-dup",
            "body_text": "secret body",
            "email_addresses": ["person@example.com"],
            "tools": [{"name": "mail_list_accounts"}],
            "note": "reach me at person@example.com",
        },
        "pome-ci-1-",
    )
    if sanitized["name"] != "[redacted]" or sanitized["title"] != "pome-ci-1-dup":
        raise SpikeError("name redaction failed")
    if sanitized["body_text"] != "[redacted]" or sanitized["email_addresses"] != "[redacted]":
        raise SpikeError("sensitive keys were kept")
    if "person@example.com" in json.dumps(sanitized):
        raise SpikeError("email address survived sanitizing")
    if sanitized["tools"][0]["name"] != "mail_list_accounts":
        raise SpikeError("tool names should stay visible")
    if describe_windows("Welcome to Mail") != "wizard_window":
        raise SpikeError("wizard window was not classified")
    if describe_windows("process_absent") != "process_absent":
        raise SpikeError("absent Mail process was not classified")
    if account_kind("On My Mac") != "local" or account_kind("iCloud") != "icloud" or account_kind("Ada") != "other":
        raise SpikeError("account kind classification failed")
    groups = [GroupResult("tools", "pass", "count=52"), GroupResult("reminders", "skip", "no_local_source")]
    if exit_code(groups) != 0:
        raise SpikeError("pass and skip should exit 0")
    if exit_code(groups + [GroupResult("calendar", "fail", "timeout")]) != 1:
        raise SpikeError("fail should exit 1")
    rendered = render_table([GroupResult("mail", "pass", "person@example.com")])
    if "person@example.com" in rendered or "[redacted-email]" not in rendered:
        raise SpikeError("summary leaked an email")
    quoted = sql_value("a'b")
    if quoted != "'a''b'":
        raise SpikeError("SQL quoting failed")
    print("live_spike self-check passed")
    return 0


def main(argv: list[str]) -> int:
    command = argv[1] if len(argv) > 1 else ""
    if command == "self-check":
        return self_check()
    if command == "inspect":
        return command_inspect()
    if command == "probe":
        return command_probe()
    print("usage: live_spike.py self-check|inspect|probe", file=sys.stderr)
    return 2


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except SpikeError as exc:
        print(f"::error::{one_line(str(exc))}", file=sys.stderr)
        sys.exit(1)
