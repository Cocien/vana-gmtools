#!/usr/bin/env python3
"""Build mods/gmtools/catalog.lua from the server's GM command scripts.

Reads each scripts/commands/*.lua file (read only) and writes a Lua table of
name, permission, params, usage and a one-line description. Usage comes from
the script's own text, in this order: a printToPlayer line, the "-- func:"
comment when it shows placeholders, then the onTrigger argument names.
"""

from __future__ import annotations

import argparse
import os
import re
import sys
from pathlib import Path

DEFAULT_COMMANDS = Path(os.environ.get("LSB_COMMANDS", "../server/scripts/commands"))  # an LSB checkout next to this repo
DEFAULT_OUT = Path(__file__).resolve().parents[1] / "mods" / "gmtools" / "catalog.lua"

PARAM_LETTERS = frozenset("bsid")
LETTER_WORD = {"b": "arguments", "s": "text", "i": "number", "d": "number"}


class CatalogError(Exception):
    pass


def _lua_string(text: str) -> str:
    return '"' + (
        text.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\r", "\\r")
        .replace("\n", "\\n")
    ) + '"'


def _cap(text: str) -> str:
    text = re.sub(r"\s+", " ", text).strip()
    if len(text) > 400:
        return text[:397].rstrip() + "..."
    return text


def description(text: str) -> str:
    """First '-- desc:' line, plus comment lines that continue it.

    Headers are matched either way around (`desc` / `Desc`). A file with no
    description falls back to the opening comment block.
    """
    parts: list[str] = []
    started = False
    for line in text.splitlines():
        if not started:
            match = re.match(r"^--\s*desc:\s*(.*)$", line, re.I)
            if match:
                parts.append(match.group(1).strip())
                started = True
            continue
        if line.startswith("---") or not line.startswith("--"):
            break
        if re.match(r"^--\s*(func|desc|note|param)\b", line, re.I) or line.startswith("--@"):
            break
        match = re.match(r"^--\s?(.*)$", line)
        if not match:
            break
        extra = match.group(1).strip()
        if extra:
            parts.append(extra)
    desc = _cap(" ".join(parts))
    if desc:
        return desc
    header: list[str] = []
    for line in text.splitlines():
        if line.startswith("---"):
            if header:
                break
            continue
        if line.startswith("--"):
            body = re.sub(r"^--\s?", "", line).strip()
            if not body or body.startswith("@"):
                continue
            if re.fullmatch(r"(func|desc|note|commands):?", body, re.I):
                continue
            body = re.sub(r"^(?:func|desc|note|commands):\s*", "", body, count=1, flags=re.I)
            if body:
                header.append(body)
            continue
        if header:
            break
    return _cap(" ".join(header)) or "No description in the command file."


def _unescape_lua(text: str) -> str:
    return re.sub(r"\\(['\"\\])", r"\1", text)


def _print_usages(text: str, name: str) -> str | None:
    # A usage string can contain \' or \". Stop at the matching quote, not the first one.
    # A line for a different command (mission.lua prints "!quest ...") is not this usage.
    found: list[str] = []
    pattern = re.compile(r"""printToPlayer\(\s*(['"])(! (?:\\.|(?!\1).)* )\1""", re.S | re.X)
    for match in pattern.finditer(text):
        line = _unescape_lua(match.group(2))
        found.append(re.sub(r"\s+", " ", line).strip())
    own = [line for line in found if re.match(rf"^!{re.escape(name)}\b", line, re.I)]
    with_placeholders = [line for line in own if "<" in line or "(" in line or "{" in line]
    if with_placeholders:
        return with_placeholders[0]
    if own:
        return own[0]
    return None


def _func_usage(text: str, name: str) -> str | None:
    """Use a '-- func:' line only when it is a placeholder list, not a sentence.

    mission.lua's func line continues into prose after a comma. That prose is
    cut, and a placeholder written as 'optional <player-name>' becomes
    '(player-name)' so the field is optional.
    """
    match = re.search(r"^--\s*func:\s*(.+)$", text, re.I | re.M)
    if not match:
        return None
    func = re.sub(r"\s+", " ", match.group(1)).strip().lstrip("!")
    func = func.split(",", 1)[0].strip()
    if not re.match(rf"^{re.escape(name)}\b", func, re.I):
        return None
    rest = func[len(name):].strip()
    bits: list[str] = []
    while rest:
        optional = False
        opt = re.match(r"optional\s+", rest, re.I)
        if opt:
            optional = True
            rest = rest[opt.end():]
        ph = re.match(r"(<[^>]+>|\([^)]+\)|\{[^}]+\})", rest)
        if not ph:
            return None
        token = ph.group(1)
        if optional and token[0] in "<{":
            token = "(" + token[1:-1] + ")"
        bits.append(token)
        rest = rest[ph.end():].strip()
    if not bits:
        return None
    return "!" + name + " " + " ".join(bits)


def _signature_names(text: str) -> list[str]:
    patterns = (
        r"onTrigger\s*=\s*function\s*\(([^)]*)\)",
        r"function\s+commandObj\.onTrigger\s*\(([^)]*)\)",
    )
    raw = None
    for pattern in patterns:
        match = re.search(pattern, text, re.S)
        if match:
            raw = match.group(1)
            break
    if raw is None:
        return []
    names: list[str] = []
    parts = [part.strip() for part in raw.split(",")]
    for part in parts[1:]:
        ident = re.match(r"^[A-Za-z_][A-Za-z0-9_]*", part)
        if ident and ident.group(0) != "...":
            names.append(ident.group(0))
    return names


def _synth_usage(name: str, params: str, arg_names: list[str]) -> str:
    if params == "":
        return f"!{name}"
    if params == "b":
        label = arg_names[0] if arg_names else "arguments"
        return f"!{name} <{label}>"
    bits: list[str] = []
    for index, letter in enumerate(params):
        if index < len(arg_names):
            label = arg_names[index]
        else:
            label = f"{LETTER_WORD.get(letter, 'arg')} {index + 1}"
        if index == 0:
            bits.append(f"<{label}>")
        else:
            bits.append(f"({label})")
    return f"!{name} " + " ".join(bits)


def usage_for(text: str, name: str, params: str) -> str:
    printed = _print_usages(text, name)
    if printed:
        return printed
    func = _func_usage(text, name)
    if func:
        return func
    return _synth_usage(name, params, _signature_names(text))


def parse_command(text: str, name: str) -> dict:
    block = re.search(r"cmdprops\s*=\s*\{([^}]*)\}", text, re.S)
    if not block:
        raise CatalogError(f"{name}: no cmdprops table")
    body = block.group(1)
    perm = re.search(r"permission\s*=\s*(-?\d+)", body)
    params = re.search(r"""parameters\s*=\s*(['"])(.*?)\1""", body, re.S)
    if not perm or not params:
        raise CatalogError(f"{name}: cmdprops needs permission and parameters")
    param_text = params.group(2).strip()
    if not set(param_text) <= PARAM_LETTERS:
        raise CatalogError(f"{name}: unsupported parameter letters {param_text!r}")
    return {
        "name": name,
        "permission": int(perm.group(1)),
        "params": param_text,
        "usage": usage_for(text, name, param_text),
        "desc": description(text),
    }


def load_commands(directory: Path) -> list[dict]:
    files = sorted(path for path in directory.glob("*.lua") if path.is_file())
    if not files:
        raise CatalogError(f"no command scripts in {directory}")
    entries = []
    for path in files:
        text = path.read_text(encoding="utf-8")
        entries.append(parse_command(text, path.stem))
    entries.sort(key=lambda entry: entry["name"])
    return entries


def to_lua(entries: list[dict]) -> str:
    lines = [
        "-- Generated by tools/gen_catalog.py. Do not edit.",
        "-- Regenerate after the server's scripts/commands change.",
        "return {",
    ]
    for entry in entries:
        lines.append("  {")
        lines.append(f"    name = {_lua_string(entry['name'])},")
        lines.append(f"    permission = {int(entry['permission'])},")
        lines.append(f"    params = {_lua_string(entry['params'])},")
        lines.append(f"    usage = {_lua_string(entry['usage'])},")
        lines.append(f"    desc = {_lua_string(entry['desc'])},")
        lines.append("  },")
    lines.append("}")
    lines.append("")
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--commands", type=Path, default=DEFAULT_COMMANDS)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT)
    args = parser.parse_args(argv)
    try:
        entries = load_commands(args.commands)
    except (CatalogError, OSError) as exc:
        print(f"gen_catalog: {exc}", file=sys.stderr)
        return 1
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(to_lua(entries), encoding="utf-8")
    print(f"wrote {len(entries)} commands to {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
