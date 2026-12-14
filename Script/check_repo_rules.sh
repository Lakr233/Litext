#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

python3 - <<'PY'
import hashlib
import pathlib
import re
import subprocess
import sys

root = pathlib.Path.cwd()
errors: list[str] = []


def fail(msg: str) -> None:
    errors.append(msg)


# 1. Package.swift platform floors and Swift 6 language mode.
package_swift = (root / "Package.swift").read_text(encoding="utf-8")
required_package_tokens = [
    ".iOS(.v15)",
    ".macCatalyst(.v15)",
    ".macOS(.v12)",
    ".tvOS(.v15)",
    ".visionOS(.v1)",
    ".watchOS(.v8)",
    ".swiftLanguageMode(.v6)",
]
for token in required_package_tokens:
    if token not in package_swift:
        fail(f"Package.swift is missing required platform/language token: {token}")

# 2. Xcode project signing settings must stay untouched, and -allowProvisioningUpdates is forbidden.
pbxproj_path = root / "LitextCatalog/LitextCatalog.xcodeproj/project.pbxproj"
pbxproj_text = pbxproj_path.read_text(encoding="utf-8")
signing_lines = [
    line.strip()
    for line in pbxproj_text.splitlines()
    if re.search(r"\b(DEVELOPMENT_TEAM|CODE_SIGN_STYLE|CODE_SIGN_IDENTITY|PROVISIONING_PROFILE)", line)
]
expected_signing_digest = "6f8be20a651bf0ad28994624fe6fdf2ee3cdc194ee2e5cd65ea33549ccf5859d"
actual_signing_digest = hashlib.sha256("\n".join(signing_lines).encode("utf-8")).hexdigest()
if actual_signing_digest != expected_signing_digest:
    fail(
        "LitextCatalog/LitextCatalog.xcodeproj/project.pbxproj signing settings changed "
        "(do not modify DEVELOPMENT_TEAM, CODE_SIGN_STYLE, or other signing settings)."
    )

provisioning_flag = "-allowProvisioningUpdates"
provisioning_scan_files = [pbxproj_path]
for folder in ("Script", ".github"):
    folder_path = root / folder
    if folder_path.exists():
        provisioning_scan_files.extend(p for p in folder_path.rglob("*") if p.is_file())
for path in provisioning_scan_files:
    rel = path.relative_to(root).as_posix()
    if rel == "Script/check_repo_rules.sh":
        continue
    text = path.read_text(encoding="utf-8", errors="ignore")
    if provisioning_flag in text:
        fail(f"Forbidden flag {provisioning_flag} found in {rel}")

# 3. No personal/machine-specific paths (/Users/, /home/) in any tracked file.
tracked = subprocess.check_output(["git", "ls-files", "-z"]).split(b"\x00")
personal_path_re = re.compile(r"(/Users/|/home/)")
excluded_personal_scan = {"Script/check_repo_rules.sh", ".swiftlint.yml"}
for raw_path in tracked:
    if not raw_path:
        continue
    rel = raw_path.decode("utf-8")
    if rel in excluded_personal_scan:
        continue
    full_path = root / rel
    if not full_path.is_file():
        continue
    content = full_path.read_bytes()
    if b"\x00" in content:
        continue
    text = content.decode("utf-8", errors="ignore")
    for line_no, line in enumerate(text.splitlines(), start=1):
        if personal_path_re.search(line):
            fail(f"Personal/machine-specific path found in {rel}:{line_no}")

# 4. No TextKit types in Sources/.
textkit_re = re.compile(
    r"\b(NSTextLayoutManager|NSTextContentManager|NSLayoutManager|NSTextView)\b"
    r"|\bUITextView\b(?!\.textDidBeginEditingNotification)"
)
for swift_file in sorted((root / "Sources").rglob("*.swift")):
    rel = swift_file.relative_to(root).as_posix()
    text = swift_file.read_text(encoding="utf-8")
    for line_no, line in enumerate(text.splitlines(), start=1):
        match = textkit_re.search(line)
        if match:
            fail(f"Forbidden TextKit symbol '{match.group(0)}' found in {rel}:{line_no}")

# 5. Every *@AppKit.swift file in Sources/ must have an #if canImport(AppKit) guard.
appkit_files = sorted((root / "Sources").rglob("*@AppKit.swift"))
for appkit_file in appkit_files:
    rel = appkit_file.relative_to(root).as_posix()
    text = appkit_file.read_text(encoding="utf-8")
    if not re.search(r"^\s*#if\b.*canImport\(AppKit\)", text, re.MULTILINE):
        fail(f"AppKit-only source file {rel} is missing an '#if canImport(AppKit)' guard")

# 6. Script/test.sh and .github/workflows/build.yml must pass unsigned xcodebuild flags.
unsigned_flags = (
    'CODE_SIGN_IDENTITY=""',
    "CODE_SIGNING_REQUIRED=NO",
    "CODE_SIGNING_ALLOWED=NO",
)
for rel in ("Script/test.sh", ".github/workflows/build.yml"):
    text = (root / rel).read_text(encoding="utf-8")
    for flag in unsigned_flags:
        if flag not in text:
            fail(f"{rel} is missing unsigned build flag: {flag}")
    lines = text.splitlines()
    i = 0
    while i < len(lines):
        if re.search(r"\bxcodebuild\b", lines[i]) and not lines[i].lstrip().startswith("#"):
            cmd_lines = [lines[i]]
            while cmd_lines[-1].rstrip().endswith("\\") and i + 1 < len(lines):
                i += 1
                cmd_lines.append(lines[i])
            cmd = " ".join(cmd_lines)
            if "-showdestinations" not in cmd:
                for flag in unsigned_flags:
                    if flag not in cmd:
                        fail(f"{rel} xcodebuild invocation is missing {flag}: {cmd_lines[0].strip()}")
        i += 1

if errors:
    for err in errors:
        print(f"[repo-policy] FAIL: {err}", file=sys.stderr)
    sys.exit(1)

print("[repo-policy] All repository policy checks passed.")
PY
