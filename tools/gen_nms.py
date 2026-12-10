#!/usr/bin/env python3
"""Build mods/gmtools/nm_catalog.lua from the server's zone mob data.

Reads data/zones/<zone>/mobs.yaml and zone.yaml (read only). An NM is a
template whose type is notorious, or a list that contains notorious. Each
spawn id of that template is one row.

Left out unless --include-instances is set: a zone whose zone.yaml type is
instanced, and a zone whose notorious templates all include battlefield.
This server's zone types have instanced, not battlefield. Arenas such as
Horlais Peak have no zone type, so the battlefield mob flag is what marks
them. An open zone that also has an ordinary NM is kept. A zone.yaml type
of battlefield is still honoured, for a file that states it.

Zone ids live in data/enums/zone.yaml (the folder name is the key). A
zone.yaml that states its own id and name wins over that.
"""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

try:
    import yaml
except ImportError:  # pragma: no cover - the test reports this plainly
    yaml = None

DEFAULT_DATA = Path(os.environ.get("LSB_DATA", "../server/data"))
DEFAULT_OUT = Path(__file__).resolve().parents[1] / "mods" / "gmtools" / "nm_catalog.lua"

# zone.yaml type tokens left out by default. This server marks instances as
# instanced. battlefield is not one of its zone types; arenas are detected
# from the mob templates. A file that does say type battlefield is left out.
EXCLUDED_TYPES = frozenset({"instanced", "battlefield"})


class CatalogError(Exception):
    pass


def _lua_string(text: str) -> str:
    return '"' + (
        text.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\r", "\\r")
        .replace("\n", "\\n")
    ) + '"'


def pretty(name: str) -> str:
    return name.replace("_", " ").strip()


def _load_yaml(path: Path):
    if yaml is None:
        raise CatalogError("PyYAML is not installed")
    try:
        text = path.read_text(encoding="utf-8")
    except OSError as exc:
        raise CatalogError(f"{path}: {exc}") from exc
    try:
        return yaml.safe_load(text)
    except yaml.YAMLError as exc:
        raise CatalogError(f"{path}: {exc}") from exc


def _as_int(value) -> int | None:
    if isinstance(value, bool) or value is None:
        return None
    if isinstance(value, int):
        return value
    if isinstance(value, str):
        token = value.strip()
        if token.isdigit():
            return int(token)
    return None


def _type_list(value) -> list[str]:
    if isinstance(value, str):
        text = value.strip()
        return [text] if text else []
    if isinstance(value, list):
        return [item.strip() for item in value if isinstance(item, str) and item.strip()]
    return []


def is_notorious(value) -> bool:
    return "notorious" in _type_list(value)


def zone_excluded(value) -> bool:
    return any(token in EXCLUDED_TYPES for token in _type_list(value))


def _levels(value) -> tuple[int, int] | None:
    # The server's own default when the spawn omits level is 0, 0.
    # A script sets the level for those NMs. Still list the spawn id.
    if value is None:
        return 0, 0
    if isinstance(value, list):
        nums = [_as_int(item) for item in value]
        if not nums or any(n is None for n in nums):
            return None
        if len(nums) == 1:
            return nums[0], nums[0]
        return nums[0], nums[1]
    one = _as_int(value)
    if one is None:
        return None
    return one, one


def load_zone_enum(data: Path) -> dict[str, int]:
    path = data / "enums" / "zone.yaml"
    if not path.is_file():
        return {}
    doc = _load_yaml(path)
    values = doc.get("values") if isinstance(doc, dict) else None
    if not isinstance(values, dict):
        raise CatalogError(f"{path}: no values table")
    out: dict[str, int] = {}
    for key, raw in values.items():
        if not isinstance(key, str):
            continue
        zone_id = _as_int(raw)
        if zone_id is None:
            raise CatalogError(f"{path}: {key} has no numeric id")
        out[key] = zone_id
    return out


def _zone_identity(folder: str, doc, enum_ids: dict[str, int]) -> tuple[int, str] | None:
    zone_id = None
    name = folder
    if isinstance(doc, dict):
        stated = _as_int(doc.get("id"))
        if stated is not None:
            zone_id = stated
        stated_name = doc.get("name")
        if isinstance(stated_name, str) and stated_name.strip():
            name = stated_name.strip()
    if zone_id is None:
        zone_id = enum_ids.get(folder)
    if zone_id is None:
        return None
    return zone_id, pretty(name)


def _template_name(key: str, body: dict) -> str:
    shown = body.get("display_name")
    if isinstance(shown, str) and shown.strip():
        return pretty(shown)
    return pretty(key)


def _nm_templates(doc: dict) -> tuple[dict[str, str], bool]:
    """Notorious template names, and whether every one of them is a battlefield mob.

    Arena zones do not set a zone type. Their notorious templates all include
    battlefield. An open zone that also has an ordinary NM is not one of those.
    """
    raw = doc.get("templates")
    if not isinstance(raw, dict):
        return {}, False
    names: dict[str, str] = {}
    battlefield_only = True
    for key, body in raw.items():
        if not isinstance(key, str) or not isinstance(body, dict):
            continue
        if not is_notorious(body.get("type")):
            continue
        names[key] = _template_name(key, body)
        if "battlefield" not in _type_list(body.get("type")):
            battlefield_only = False
    if not names:
        battlefield_only = False
    return names, battlefield_only


def _spawns(doc: dict, names: dict[str, str], zone_id: int, zone_name: str) -> tuple[list[dict], int]:
    raw = doc.get("spawns")
    if raw is None:
        return [], 0
    if not isinstance(raw, dict):
        raise CatalogError(f"zone {zone_id}: spawns is not a table")
    rows: list[dict] = []
    seen: set[int] = set()
    missing_level = 0
    for key, body in raw.items():
        if not isinstance(body, dict):
            continue
        template = body.get("template")
        if not isinstance(template, str) or template not in names:
            continue
        mob_id = _as_int(key)
        if mob_id is None or mob_id < 1 or mob_id in seen:
            continue
        level = _levels(body.get("level"))
        if level is None:
            missing_level += 1
            continue
        seen.add(mob_id)
        rows.append({
            "zone_id": zone_id,
            "zone_name": zone_name,
            "name": names[template],
            "id": mob_id,
            "lmin": level[0],
            "lmax": level[1],
        })
    return rows, missing_level


def load_nms(data: Path, include_instances: bool = False, *, only: set[str] | None = None) -> list[dict]:
    """Load NM rows. `only` limits the scan to those zone folder names.

    The full tree is large. Tests pass `only` so they read a few zones.
    """
    zones = data / "zones"
    if not zones.is_dir():
        raise CatalogError(f"no zone data in {data}")
    enum_ids = load_zone_enum(data)
    rows: list[dict] = []
    skipped = 0
    missing_level = 0
    if only is None:
        folders = sorted(path for path in zones.iterdir() if path.is_dir())
    else:
        folders = [zones / name for name in sorted(only)]
    for folder in folders:
        if not folder.is_dir():
            continue
        mobs_path = folder / "mobs.yaml"
        if not mobs_path.is_file():
            continue
        zone_path = folder / "zone.yaml"
        zone_doc = _load_yaml(zone_path) if zone_path.is_file() else {}
        if not include_instances and isinstance(zone_doc, dict) and zone_excluded(zone_doc.get("type")):
            skipped += 1
            continue
        identity = _zone_identity(folder.name, zone_doc, enum_ids)
        if identity is None:
            raise CatalogError(f"{folder.name}: zone.yaml has no id and {folder.name} is not in enums/zone.yaml")
        mobs = _load_yaml(mobs_path)
        if not isinstance(mobs, dict):
            continue
        names, battlefield_only = _nm_templates(mobs)
        if not names:
            continue
        if not include_instances and battlefield_only:
            skipped += 1
            continue
        got, missed = _spawns(mobs, names, identity[0], identity[1])
        rows.extend(got)
        missing_level += missed
    rows.sort(key=lambda row: (row["zone_name"].lower(), row["name"].lower(), row["id"]))
    load_nms.skipped_zones = skipped  # type: ignore[attr-defined]
    load_nms.missing_level = missing_level  # type: ignore[attr-defined]
    return rows


def to_lua(entries: list[dict]) -> str:
    lines = [
        "-- Generated by tools/gen_nms.py. Do not edit.",
        "-- Regenerate after the server's data/zones change.",
        "-- Instance zones, and arenas whose NMs are all battlefield mobs, are left out.",
        "return {",
    ]
    for entry in entries:
        lines.append(
            "  { zone_id = %d, zone_name = %s, name = %s, id = %d, lmin = %d, lmax = %d },"
            % (
                int(entry["zone_id"]),
                _lua_string(str(entry["zone_name"])),
                _lua_string(str(entry["name"])),
                int(entry["id"]),
                int(entry["lmin"]),
                int(entry["lmax"]),
            )
        )
    lines.append("}")
    lines.append("")
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path, default=DEFAULT_DATA)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT)
    parser.add_argument(
        "--include-instances",
        action="store_true",
        help="Include instance zones and arenas whose NMs are all battlefield mobs.",
    )
    args = parser.parse_args(argv)
    try:
        entries = load_nms(args.data, include_instances=args.include_instances)
    except (CatalogError, OSError) as exc:
        print(f"gen_nms: {exc}", file=sys.stderr)
        return 1
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(to_lua(entries), encoding="utf-8")
    skipped = getattr(load_nms, "skipped_zones", 0)
    missed = getattr(load_nms, "missing_level", 0)
    print(
        f"wrote {len(entries)} NMs to {args.out} "
        f"({skipped} instance or battlefield zones left out, {missed} spawns with an unreadable level left out)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
