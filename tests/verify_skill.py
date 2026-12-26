#!/usr/bin/env python3
"""Structural linter and deployment integrity verifier for local-toolkit-skill."""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

MAX_SKILL_LINES = 120
MAX_SKILL_BYTES = 6000
LINK_RE = re.compile(r"\[[^\]]+\]\(([^)]+)\)")
ZH_RE = re.compile(r"[\u4e00-\u9fff]")
EN_RE = re.compile(r"[A-Za-z]{4,}")


def parse_frontmatter(text: str) -> dict[str, str]:
    lines = text.splitlines()
    if not lines or lines[0].strip() != "---":
        raise ValueError("Missing opening YAML frontmatter delimiter '---'")
    end_idx = None
    for idx in range(1, len(lines)):
        if lines[idx].strip() == "---":
            end_idx = idx
            break
    if end_idx is None:
        raise ValueError("Missing closing YAML frontmatter delimiter '---'")

    fm_lines = lines[1:end_idx]
    data: dict[str, str] = {}
    current_key: str | None = None
    buf: list[str] = []

    def flush() -> None:
        nonlocal current_key, buf
        if current_key is not None:
            data[current_key] = " ".join(s.strip() for s in buf).strip()
        current_key = None
        buf = []

    for line in fm_lines:
        m = re.match(r"^([A-Za-z0-9_-]+):\s*(.*)$", line)
        if m and not line.startswith(" "):
            flush()
            current_key = m.group(1)
            val = m.group(2).strip()
            if val not in (">-", ">", "|-", "|"):
                buf.append(val)
        elif current_key is not None:
            buf.append(line)
    flush()
    return data


def check_links(md_path: Path, errors: list[str]) -> None:
    text = md_path.read_text(encoding="utf-8")
    for raw_target in LINK_RE.findall(text):
        target = raw_target.split("#", 1)[0].strip()
        if not target or target.startswith(("http://", "https://", "mailto:", "file://")):
            continue
        resolved = (md_path.parent / target).resolve()
        if not resolved.exists():
            errors.append(f"Broken relative link in {md_path.name}: {raw_target}")


def check_lf(sh_path: Path, errors: list[str]) -> None:
    raw = sh_path.read_bytes()
    if b"\r\n" in raw:
        errors.append(f"CRLF line endings found in POSIX script {sh_path} (must be LF)")


def compare_dirs(src: Path, dst: Path, errors: list[str]) -> None:
    if not dst.exists():
        errors.append(f"Installed skill directory does not exist: {dst}")
        return
    src_files = sorted(p.relative_to(src) for p in src.rglob("*") if p.is_file())
    dst_files = sorted(p.relative_to(dst) for p in dst.rglob("*") if p.is_file())
    if src_files != dst_files:
        errors.append(f"Installed file list mismatch:\n  src={src_files}\n  dst={dst_files}")
        return
    for rel in src_files:
        if (src / rel).read_bytes() != (dst / rel).read_bytes():
            errors.append(f"Installed file content differs from source: {rel}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check-installed", type=str, default="", help="Optional installed skill dir to diff against source")
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parent.parent
    skill_dir = repo_root / "skills" / "local-toolkit"
    skill_md = skill_dir / "SKILL.md"
    errors: list[str] = []

    # 1. Persisted docs check
    for doc in [repo_root / "README.md", repo_root / "docs" / "DESIGN.md"]:
        if not doc.is_file() or doc.stat().st_size < 200:
            errors.append(f"Missing or too-small persisted doc: {doc}")

    # 2. SKILL.md frontmatter & line budget
    if not skill_md.is_file():
        errors.append(f"Missing {skill_md}")
    else:
        content = skill_md.read_text(encoding="utf-8")
        line_count = len(content.splitlines())
        byte_count = skill_md.stat().st_size
        if line_count > MAX_SKILL_LINES:
            errors.append(f"SKILL.md has {line_count} lines (budget <= {MAX_SKILL_LINES})")
        if byte_count > MAX_SKILL_BYTES:
            errors.append(f"SKILL.md has {byte_count} bytes (budget <= {MAX_SKILL_BYTES})")
        if "Fast-Path" not in content:
            errors.append("SKILL.md must document the Fast-Path (Skip Probe) rule for trivial commands")
        try:
            fm = parse_frontmatter(content)
            name = fm.get("name", "")
            desc = fm.get("description", "")
            if name != skill_dir.name:
                errors.append(f"Frontmatter name '{name}' != directory name '{skill_dir.name}'")
            if not re.match(r"^[a-z0-9]+(-[a-z0-9]+)*$", name):
                errors.append(f"Frontmatter name '{name}' is not lowercase-hyphenated")
            if not desc or not EN_RE.search(desc) or not ZH_RE.search(desc):
                errors.append("Frontmatter description must contain both English and Chinese triggers")
        except ValueError as exc:
            errors.append(str(exc))

        check_links(skill_md, errors)

    # 3. References check
    ref_dir = skill_dir / "references"
    expected_refs = [
        "shell-windows.md",
        "shell-posix.md",
        "search-recipes.md",
        "structured-and-ast.md",
        "install-hints.md",
    ]
    for rname in expected_refs:
        rp = ref_dir / rname
        if not rp.is_file():
            errors.append(f"Missing reference file: {rp}")
        else:
            check_links(rp, errors)

    # 4. Required scripts & LF line endings on all .sh files
    for sp in [skill_dir / "scripts" / "probe.ps1", skill_dir / "scripts" / "probe.sh"]:
        if not sp.is_file():
            errors.append(f"Missing probe script: {sp}")
    for sh_file in repo_root.rglob("*.sh"):
        check_lf(sh_file, errors)

    # 5. Optional installed copy parity check
    if args.check_installed:
        compare_dirs(skill_dir, Path(args.check_installed), errors)

    if errors:
        for e in errors:
            print(f"[FAIL] {e}")
        return 1

    skill_bytes = skill_md.stat().st_size
    skill_lines = len(skill_md.read_text(encoding='utf-8').splitlines())
    print(f"[PASS] SKILL.md ({skill_lines} lines <= {MAX_SKILL_LINES}, {skill_bytes} bytes <= {MAX_SKILL_BYTES}), Fast-Path, frontmatter, bilingual triggers, relative links, persisted docs, and POSIX LF line endings verified.")
    if args.check_installed:
        print(f"[PASS] Installed skill directory matches source cleanly: {args.check_installed}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
