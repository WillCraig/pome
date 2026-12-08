import { existsSync, readFileSync, readdirSync, statSync, writeFileSync } from "node:fs";
import { execSync } from "node:child_process";
import { join, relative } from "node:path";

export interface VersionBaselineInfo {
  /** MAJOR.MINOR line, e.g. "0.3" (from VERSION). */
  majorMinor: string;
  /** Baseline commit SHA where the MAJOR.MINOR line started. */
  baselineCommit: string;
  /** PATCH value of the baseline commit. */
  startingPatch: number;
}

export interface ResolveOptions {
  commit?: string;
  mainRef?: string;
  cwd?: string;
}

const VERSION_RE = /^\d+\.\d+\.\d+$/;
const MAJOR_MINOR_RE = /^\d+\.\d+$/;
const SHA_RE = /^[0-9a-f]{40}$/;

export function isValidVersion(version: string): boolean {
  return VERSION_RE.test(version);
}

export function parseMajorMinor(version: string): string {
  if (!isValidVersion(version)) {
    throw new Error(`Invalid version "${version}": expected MAJOR.MINOR.PATCH`);
  }
  const parts = version.split(".");
  return `${parts[0]}.${parts[1]}`;
}

export function computePatch(startingPatch: number, countC: number, countB: number): number {
  return startingPatch + countC - countB;
}

export function computeVersion(majorMinor: string, startingPatch: number, countC: number, countB: number): string {
  const patch = computePatch(startingPatch, countC, countB);
  return `${majorMinor}.${patch}`;
}

/** PATCH the side branch will have when it lands: merge-base count + 1. */
export function computeLandingPatch(startingPatch: number, countMergeBase: number, countB: number): number {
  return computePatch(startingPatch, countMergeBase + 1, countB);
}

function git(args: string, cwd?: string): string {
  return execSync(`git ${args}`, { encoding: "utf8", cwd, stdio: ["ignore", "pipe", "pipe"] }).trim();
}

export function firstParentCount(commit: string, cwd?: string): number {
  const out = git(`rev-list --first-parent --count ${commit}`, cwd);
  const n = Number(out);
  if (!Number.isInteger(n) || n < 0) {
    throw new Error(`Unexpected first-parent count for ${commit}: "${out}"`);
  }
  return n;
}

export function mergeBase(a: string, b: string, cwd?: string): string {
  return git(`merge-base ${a} ${b}`, cwd);
}

/**
 * True when the commit sits on the first-parent chain of the default
 * branch (`git rev-list --first-parent <mainRef>`), regardless of the
 * checked-out branch name. GitHub Actions `actions/checkout` always
 * leaves HEAD detached, so the branch name cannot decide this.
 */
export function isCommitOnMainChain(opts: ResolveOptions = {}): boolean {
  const commit = opts.commit ?? "HEAD";
  const mainRef = opts.mainRef ?? resolveMainRef(opts.cwd);
  let commitSha: string;
  try {
    commitSha = git(`rev-parse ${commit}`, opts.cwd);
  } catch {
    return false;
  }
  let chain: string;
  try {
    chain = git(`rev-list --first-parent ${mainRef}`, opts.cwd);
  } catch {
    return false;
  }
  return chain.split("\n").some((line) => line.trim() === commitSha);
}

/** Prefer origin/main, fall back to local main. */
export function resolveMainRef(cwd?: string): string {
  for (const ref of ["origin/main", "main"]) {
    try {
      git(`rev-parse --verify ${ref}`, cwd);
      return ref;
    } catch {
      continue;
    }
  }
  return "main";
}

export function parseVersionFile(text: string): VersionBaselineInfo {
  const fields: Record<string, string> = {};
  for (const line of text.split("\n")) {
    const trimmed = line.trim();
    if (trimmed === "" || trimmed.startsWith("#")) continue;
    const eq = trimmed.indexOf("=");
    if (eq === -1) throw new Error(`Malformed VERSION line "${line}": expected KEY=VALUE`);
    fields[trimmed.slice(0, eq).trim()] = trimmed.slice(eq + 1).trim();
  }
  const majorMinor = fields["MAJOR_MINOR"] ?? "";
  const baselineCommit = fields["BASELINE"] ?? "";
  const startingPatchRaw = fields["STARTING_PATCH"] ?? "";
  if (!MAJOR_MINOR_RE.test(majorMinor)) {
    throw new Error(`VERSION MAJOR_MINOR must be MAJOR.MINOR, got "${majorMinor}"`);
  }
  if (!SHA_RE.test(baselineCommit)) {
    throw new Error(`VERSION BASELINE must be a 40-char commit SHA, got "${baselineCommit}"`);
  }
  if (!/^\d+$/.test(startingPatchRaw)) {
    throw new Error(`VERSION STARTING_PATCH must be a non-negative integer, got "${startingPatchRaw}"`);
  }
  return { majorMinor, baselineCommit, startingPatch: Number(startingPatchRaw) };
}

export function readBaseline(cwd?: string): VersionBaselineInfo {
  const root = cwd ?? process.cwd();
  const raw = readFileSync(join(root, "VERSION"), "utf8");
  return parseVersionFile(raw);
}

/** Version of the given commit itself (correct when on main). */
export function resolveHeadVersion(opts: ResolveOptions = {}): string {
  const info = readBaseline(opts.cwd);
  const countB = firstParentCount(info.baselineCommit, opts.cwd);
  const countC = firstParentCount(opts.commit ?? "HEAD", opts.cwd);
  return computeVersion(info.majorMinor, info.startingPatch, countC, countB);
}

/** Version the current HEAD will have once merged onto main. */
export function resolveLandingVersion(opts: ResolveOptions = {}): string {
  const info = readBaseline(opts.cwd);
  const countB = firstParentCount(info.baselineCommit, opts.cwd);
  const mainRef = opts.mainRef ?? resolveMainRef(opts.cwd);
  const base = mergeBase(opts.commit ?? "HEAD", mainRef, opts.cwd);
  const countBase = firstParentCount(base, opts.cwd);
  const patch = computeLandingPatch(info.startingPatch, countBase, countB);
  return `${info.majorMinor}.${patch}`;
}

/**
 * App version for the current checkout: HEAD's version when HEAD is on
 * the default branch's first-parent chain, otherwise the landing
 * version (merge-base + 1) for a side branch (see rule point 2).
 * Branch names are not used: checkout is detached in CI.
 */
export function resolveVersion(opts: ResolveOptions = {}): string {
  const mainRef = opts.mainRef ?? resolveMainRef(opts.cwd);
  const commit = opts.commit ?? "HEAD";
  if (commit !== "HEAD") {
    return resolveHeadVersion({ ...opts, mainRef, commit });
  }
  if (isCommitOnMainChain({ commit, mainRef, cwd: opts.cwd })) {
    return resolveHeadVersion({ ...opts, mainRef, commit });
  }
  return resolveLandingVersion({ ...opts, mainRef, commit });
}

/**
 * CFBundleVersion for the current checkout (rule point 6): the
 * first-parent commit count of the commit being built. A side branch
 * stamps where it will land (merge-base count + 1), so each upload
 * matches exactly one commit on main.
 */
export function resolveBuildNumber(opts: ResolveOptions = {}): number {
  const mainRef = opts.mainRef ?? resolveMainRef(opts.cwd);
  const commit = opts.commit ?? "HEAD";
  if (commit !== "HEAD") {
    return firstParentCount(commit, opts.cwd);
  }
  if (isCommitOnMainChain({ commit, mainRef, cwd: opts.cwd })) {
    return firstParentCount(commit, opts.cwd);
  }
  const base = mergeBase(commit, mainRef, opts.cwd);
  return firstParentCount(base, opts.cwd) + 1;
}

export const GENERATED_SWIFT_RELATIVE = join("Sources", "PomeCore", "PomeGeneratedVersion.swift");

/**
 * Tracked placeholder in the generated file, so a fresh clone compiles
 * with no generation step. Clearly not a release version; --check fails
 * if a build still reports it. The runtime never reads git, so a source
 * zip build simply reports this placeholder instead of crashing.
 */
export const PLACEHOLDER_VERSION = "0.0.0-unstamped";

/** Stamp the git-derived version into the tracked Swift file for a build. */
export function writeGeneratedSwift(version: string, cwd?: string): string {
  const root = cwd ?? process.cwd();
  const target = join(root, GENERATED_SWIFT_RELATIVE);
  const content = `// Stamped by scripts/version.ts --write-swift; do not edit by hand.
// PATCH is computed from git at build time. CI never commits this file.
public enum PomeGeneratedVersion {
    public static let version = "${version}"
}
`;
  writeFileSync(target, content);
  return target;
}

export function readGeneratedSwiftVersion(cwd?: string): string | null {
  const target = join(cwd ?? process.cwd(), GENERATED_SWIFT_RELATIVE);
  if (!existsSync(target)) return null;
  const match = readFileSync(target, "utf8").match(/public static let version = "([^"]+)"/);
  return match ? match[1] : null;
}

export const INFO_PLIST_RELATIVE = join("native", "Info.plist");

/**
 * Checked-in fallbacks for native/Info.plist. Obviously fake so a fresh
 * clone still links (the plist is embedded at link time), and --check
 * fails if a build still embeds them.
 */
export const PLIST_SHORT_PLACEHOLDER = "0.0.0";
export const PLIST_BUILD_PLACEHOLDER = "0";

export interface PlistVersions {
  shortVersion: string | null;
  buildVersion: string | null;
}

export function readPlistVersions(cwd?: string): PlistVersions {
  const target = join(cwd ?? process.cwd(), INFO_PLIST_RELATIVE);
  const text = readFileSync(target, "utf8");
  const short = text.match(/<key>CFBundleShortVersionString<\/key>\s*<string>([^<]*)<\/string>/);
  const build = text.match(/<key>CFBundleVersion<\/key>\s*<string>([^<]*)<\/string>/);
  return { shortVersion: short ? short[1] : null, buildVersion: build ? build[1] : null };
}

/** Stamp the git-derived version and build number into native/Info.plist. */
export function writePlist(version: string, buildNumber: number, cwd?: string): string {
  const target = join(cwd ?? process.cwd(), INFO_PLIST_RELATIVE);
  let text = readFileSync(target, "utf8");
  text = text.replace(
    /(<key>CFBundleShortVersionString<\/key>\s*<string>)[^<]*(<\/string>)/,
    `$1${version}$2`,
  );
  text = text.replace(
    /(<key>CFBundleVersion<\/key>\s*<string>)[^<]*(<\/string>)/,
    `$1${buildNumber}$2`,
  );
  writeFileSync(target, text);
  return target;
}

/**
 * Find hardcoded three-part version strings in app sources, skills, and
 * the README, so the app reports the computed version instead of a
 * typed one. The generated file is excluded: it may hold only the
 * placeholder or a stamp that --check then verifies against the
 * computed version, so --check guards it. Tests are also excluded
 * (they may name versions in fixtures), as are dated research notes
 * and CHANGELOG history, which keep their historical numbers.
 */
export function findHardcodedVersionStrings(cwd?: string): string[] {
  const root = cwd ?? process.cwd();
  const hits: string[] = [];
  const pattern = /"\d+\.\d+\.\d+"/;
  const scanFile = (full: string): void => {
    if (pattern.test(readFileSync(full, "utf8"))) hits.push(relative(root, full));
  };
  const walk = (current: string): void => {
    for (const entry of readdirSync(current)) {
      const full = join(current, entry);
      const st = statSync(full);
      if (st.isDirectory()) {
        walk(full);
      } else if (
        full.endsWith(".swift") ||
        full.endsWith(".sh") ||
        full.endsWith(".md") ||
        full.endsWith(".py")
      ) {
        if (full !== join(root, GENERATED_SWIFT_RELATIVE)) scanFile(full);
      }
    }
  };
  for (const dirName of ["Sources", "skills", ".cursor/skills"]) {
    const dir = join(root, dirName);
    if (existsSync(dir)) walk(dir);
  }
  const readme = join(root, "README.md");
  if (existsSync(readme)) scanFile(readme);
  return hits;
}

/** Locate every built `pm` executable under .build or build/swiftpm. */
export function findBuiltExecutables(cwd?: string): string[] {
  const root = cwd ?? process.cwd();
  const found: string[] = [];
  for (const base of [join(root, ".build"), join(root, "build", "swiftpm")]) {
    for (const config of ["debug", "release"]) {
      const candidate = join(base, config, "pm");
      if (existsSync(candidate) && statSync(candidate).isFile()) found.push(candidate);
    }
  }
  return found;
}

/** Version the built `pm` binary reports via `--version`. */
export function builtProductVersion(exe: string): string | null {
  try {
    const out = execSync(`"${exe}" --version`, { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] }).trim();
    const match = out.match(/^pm\s+(\S+)$/);
    return match ? match[1] : null;
  } catch {
    return null;
  }
}

export function checkIntentionalBump(input: {
  baseRef: string;
  labels: string[];
  body: string;
  cwd?: string;
}): { changed: boolean; declared: boolean } {
  const cwd = input.cwd;
  const show = (ref: string): VersionBaselineInfo => {
    const out = execSync(`git show ${ref}:VERSION`, {
      encoding: "utf8",
      cwd,
      stdio: ["ignore", "pipe", "pipe"],
    });
    return parseVersionFile(out);
  };
  let baseInfo: VersionBaselineInfo;
  try {
    baseInfo = show(input.baseRef);
  } catch {
    // Establishing the first baseline (base had no VERSION) is setup, not a bump.
    return { changed: false, declared: true };
  }
  const headInfo = readBaseline(cwd);
  const changed =
    baseInfo.majorMinor !== headInfo.majorMinor ||
    baseInfo.baselineCommit !== headInfo.baselineCommit ||
    baseInfo.startingPatch !== headInfo.startingPatch;
  if (!changed) return { changed: false, declared: true };
  const hasLabel = input.labels.some((label) => label.toLowerCase() === "version-bump");
  const bodyDeclares = /version-bump/i.test(input.body);
  return { changed: true, declared: hasLabel || bodyDeclares };
}

function main(): void {
  const args = process.argv.slice(2);
  const hasCheck = args.includes("--check");
  if (!hasCheck) {
    const version = resolveVersion();
    if (!isValidVersion(version)) {
      console.error(`Computed version "${version}" is not MAJOR.MINOR.PATCH`);
      process.exit(1);
    }
    if (args.includes("--write-swift")) {
      writeGeneratedSwift(version);
    }
    if (args.includes("--write-plist")) {
      writePlist(version, resolveBuildNumber());
    }
    console.log(version);
    return;
  }
  const version = resolveVersion();
  if (!isValidVersion(version)) {
    console.error(`Computed version "${version}" is not MAJOR.MINOR.PATCH`);
    process.exit(1);
  }
  const info = readBaseline();
  if (!version.startsWith(`${info.majorMinor}.`)) {
    console.error(`Computed version "${version}" does not start with MAJOR.MINOR "${info.majorMinor}" from VERSION`);
    process.exit(1);
  }
  const generated = readGeneratedSwiftVersion();
  if (generated === PLACEHOLDER_VERSION) {
    console.error(`Generated Swift version is still the placeholder "${PLACEHOLDER_VERSION}" (re-run with --write-swift)`);
    process.exit(1);
  }
  if (generated !== null && generated !== version) {
    console.error(`Generated Swift version "${generated}" does not match computed version "${version}" (re-run with --write-swift)`);
    process.exit(1);
  }
  const plist = readPlistVersions();
  if (plist.shortVersion === null || plist.buildVersion === null) {
    console.error("native/Info.plist is missing CFBundleShortVersionString or CFBundleVersion");
    process.exit(1);
  }
  if (plist.shortVersion === PLIST_SHORT_PLACEHOLDER && plist.buildVersion === PLIST_BUILD_PLACEHOLDER) {
    console.error(
      `native/Info.plist still holds the fake ${PLIST_SHORT_PLACEHOLDER} / ${PLIST_BUILD_PLACEHOLDER} fallbacks (re-run with --write-plist)`,
    );
    process.exit(1);
  }
  if (plist.shortVersion !== version) {
    console.error(`native/Info.plist CFBundleShortVersionString "${plist.shortVersion}" does not match computed version "${version}" (re-run with --write-plist)`);
    process.exit(1);
  }
  const buildNumber = resolveBuildNumber();
  if (plist.buildVersion !== String(buildNumber)) {
    console.error(`native/Info.plist CFBundleVersion "${plist.buildVersion}" does not match computed build number "${buildNumber}" (re-run with --write-plist)`);
    process.exit(1);
  }
  const hardcoded = findHardcodedVersionStrings();
  if (hardcoded.length > 0) {
    console.error(`Hardcoded version strings found (use the computed version): ${hardcoded.join(", ")}`);
    process.exit(1);
  }
  const requireBuilt = args.includes("--check-built");
  const executables = findBuiltExecutables();
  if (requireBuilt && executables.length === 0) {
    console.error("No built pm executable found under .build for --check-built");
    process.exit(1);
  }
  for (const exe of executables) {
    const reported = builtProductVersion(exe);
    if (reported !== version) {
      console.error(`Built product ${relative(process.cwd(), exe)} reports "${reported ?? "?"}" but computed version is "${version}"`);
      process.exit(1);
    }
  }
  const eventName = process.env["GITHUB_EVENT_NAME"] ?? "";
  const baseRefFlag = args.find((a) => a.startsWith("--base-ref="));
  const baseRef = baseRefFlag ? baseRefFlag.slice("--base-ref=".length) : (process.env["BASE_REF"] ?? "origin/main");
  const isPR = eventName === "pull_request" || baseRefFlag !== undefined;
  if (isPR) {
    let labels: string[] = [];
    try {
      labels = JSON.parse(process.env["PR_LABELS"] ?? "[]") as string[];
    } catch {
      labels = [];
    }
    const body = process.env["PR_BODY"] ?? "";
    const result = checkIntentionalBump({ baseRef, labels, body });
    if (result.changed && !result.declared) {
      console.error(
        `MAJOR.MINOR or baseline changed vs ${baseRef} without a deliberate bump (add the "version-bump" label or mention version-bump in the PR body)`,
      );
      process.exit(1);
    }
  }
  console.log(version);
}

const invokedAsScript = process.argv[1] !== undefined && process.argv[1].endsWith("version.ts");
if (invokedAsScript) {
  main();
}
