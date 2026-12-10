#!/usr/bin/env python3
"""Tests for tools/gen_nms.py, including the real zone data when it is present."""

from __future__ import annotations

import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import gen_nms  # noqa: E402


def _write(root: Path, relative: str, text: str) -> None:
    path = root / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


ENUM = """
meta:
  cpp:
    underlying: uint16_t
values:
  aaa_dunes: 1
  south_gustaberg: 107
  periqia: 56
  horlais_peak: 139
  named_in_file: 200
  cliffs: 300
  mixed_fields: 301
  quiet: 302
"""

AAA = """
type: [outdoors]
"""

AAA_MOBS = """
templates:
  Zebra:
    type: [notorious]
  Crab:
    type: [normal]
  Quoted:
    display_name: 'Foe "Bob"'
    type: notorious
spawns:
  5:
    template: Zebra
    level: [3, 4]
  9:
    template: Crab
    level: [1, 1]
  4:
    template: Quoted
    level: 2
  8:
    script: Nobody
"""

GUST = """
type: [outdoors]
"""

GUST_MOBS = """
templates:
  Leaping_Lizzy:
    type: [notorious]
  Rock_Lizard:
    type: [normal]
  Event_Nm:
    type: [notorious, event]
spawns:
  17215888:
    template: Leaping_Lizzy
    level: [10, 11]
  17215868:
    template: Leaping_Lizzy
    level: [10, 11]
  100:
    template: Rock_Lizard
    level: [7, 8]
  50:
    template: Event_Nm
    level: [12, 12]
"""

INSTANCE = """
type: [instanced]
"""

INSTANCE_MOBS = """
templates:
  Leaping_Lizzy:
    type: [notorious]
spawns:
  17000001:
    template: Leaping_Lizzy
    level: [80, 80]
"""

BATTLE = """
type: [battlefield]
"""

BATTLE_MOBS = """
templates:
  Maat:
    type: [notorious, battlefield]
spawns:
  17000002:
    template: Maat
    level: [70, 70]
"""

NAMED = """
id: 222
name: Custom_Name
type: [city]
"""

NAMED_MOBS = """
templates:
  Herald:
    type: [notorious]
spawns:
  77:
    template: Herald
    level: [1, 2]
"""

CLIFFS = """
misc: [mazurka]
"""

CLIFFS_MOBS = """
templates:
  Maat:
    type: [notorious, battlefield]
spawns:
  17000003:
    template: Maat
    level: [70, 70]
"""

MIXED = """
type: [outdoors]
"""

MIXED_MOBS = """
templates:
  Plain_Nm:
    type: [notorious]
  Arena_Nm:
    type: [notorious, battlefield]
spawns:
  60:
    template: Plain_Nm
    level: [5, 6]
  61:
    template: Arena_Nm
    level: [7, 8]
"""

QUIET_MOBS = """
templates:
  Nobody:
    type: [notorious]
"""


def _fixture(root: Path) -> None:
    _write(root, "enums/zone.yaml", ENUM)
    _write(root, "zones/aaa_dunes/zone.yaml", AAA)
    _write(root, "zones/aaa_dunes/mobs.yaml", AAA_MOBS)
    _write(root, "zones/south_gustaberg/zone.yaml", GUST)
    _write(root, "zones/south_gustaberg/mobs.yaml", GUST_MOBS)
    _write(root, "zones/periqia/zone.yaml", INSTANCE)
    _write(root, "zones/periqia/mobs.yaml", INSTANCE_MOBS)
    _write(root, "zones/horlais_peak/zone.yaml", BATTLE)
    _write(root, "zones/horlais_peak/mobs.yaml", BATTLE_MOBS)
    _write(root, "zones/named_in_file/zone.yaml", NAMED)
    _write(root, "zones/named_in_file/mobs.yaml", NAMED_MOBS)
    _write(root, "zones/cliffs/zone.yaml", CLIFFS)
    _write(root, "zones/cliffs/mobs.yaml", CLIFFS_MOBS)
    _write(root, "zones/mixed_fields/zone.yaml", MIXED)
    _write(root, "zones/mixed_fields/mobs.yaml", MIXED_MOBS)
    _write(root, "zones/quiet/mobs.yaml", QUIET_MOBS)


class FixtureTests(unittest.TestCase):
    def setUp(self):
        if gen_nms.yaml is None:
            self.skipTest("PyYAML is not installed")

    def test_rows_sort_names_and_skip_special_zones(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _fixture(root)
            rows = gen_nms.load_nms(root)
        by_id = {row["id"]: row for row in rows}
        self.assertEqual(
            [row["id"] for row in rows],
            [4, 5, 77, 61, 60, 50, 17215868, 17215888],
        )
        self.assertEqual(by_id[4]["name"], 'Foe "Bob"')
        self.assertEqual(by_id[4]["lmin"], 2)
        self.assertEqual(by_id[4]["lmax"], 2)
        self.assertEqual(by_id[5]["zone_name"], "aaa dunes")
        self.assertEqual(by_id[5]["zone_id"], 1)
        lizzy = [row for row in rows if row["name"] == "Leaping Lizzy"]
        self.assertEqual([row["id"] for row in lizzy], [17215868, 17215888])
        self.assertEqual(lizzy[0]["lmin"], 10)
        self.assertEqual(lizzy[0]["lmax"], 11)
        self.assertEqual(by_id[50]["name"], "Event Nm")
        self.assertEqual(by_id[77]["zone_id"], 222)
        self.assertEqual(by_id[77]["zone_name"], "Custom Name")
        self.assertNotIn(9, by_id)
        self.assertNotIn(17000001, by_id)
        self.assertNotIn(17000002, by_id)
        self.assertNotIn(17000003, by_id)
        self.assertNotIn(100, by_id)
        self.assertEqual(by_id[60]["name"], "Plain Nm")
        self.assertEqual(by_id[61]["name"], "Arena Nm")

    def test_include_instances_puts_the_special_zones_back(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _fixture(root)
            rows = gen_nms.load_nms(root, include_instances=True)
        ids = {row["id"] for row in rows}
        self.assertIn(17000001, ids)
        self.assertIn(17000002, ids)
        self.assertIn(17000003, ids)
        self.assertIn(17215868, ids)

    def test_lua_escapes_quotes(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _fixture(root)
            lua = gen_nms.to_lua(gen_nms.load_nms(root))
        self.assertTrue(lua.startswith("-- Generated by tools/gen_nms.py."))
        self.assertIn('\\"Bob\\"', lua)
        self.assertIn("id = 17215868", lua)
        self.assertNotIn("periqia", lua)
        for line in lua.splitlines():
            if "name = " in line:
                self.assertTrue(line.endswith(","))

    def test_only_reads_the_named_zones(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _fixture(root)
            rows = gen_nms.load_nms(root, only={"south_gustaberg"})
        self.assertEqual([row["id"] for row in rows], [50, 17215868, 17215888])
        self.assertTrue(all(row["zone_id"] == 107 for row in rows))

    def test_missing_data_is_an_error(self):
        with tempfile.TemporaryDirectory() as tmp:
            with self.assertRaises(gen_nms.CatalogError):
                gen_nms.load_nms(Path(tmp))


def _real_data() -> Path | None:
    """LSB_DATA, or ../server/data next to this repo. No other paths."""
    candidates = []
    env = os.environ.get("LSB_DATA")
    if env:
        candidates.append(Path(env))
    repo = Path(__file__).resolve().parents[1]
    candidates.append(repo.parent / "server" / "data")
    candidates.append(Path("../server/data"))
    seen = set()
    for path in candidates:
        key = str(path)
        if key in seen:
            continue
        seen.add(key)
        if (path / "zones").is_dir() and (path / "enums" / "zone.yaml").is_file():
            return path
    return None


# A full pass over every zone's mobs.yaml takes minutes. The default test
# reads the zones the assertions name. LSB_NM_FULL=1 runs the full scan.
OPEN_ZONES = frozenset({
    "south_gustaberg",
    "valkurm_dunes",
    "abyssea_altepa",
    "xarcabard",
    "dynamis_xarcabard",
})
ARENA_ZONES = frozenset({
    "horlais_peak",
    "waughroon_shrine",
    "balgas_dais",
    "qubia_arena",
    "boneyard_gully",
})
INSTANCE_ZONES = frozenset({"nyzul_isle", "periqia"})


class RealDataTests(unittest.TestCase):
    def setUp(self):
        if gen_nms.yaml is None:
            self.skipTest("PyYAML is not installed")
        data = _real_data()
        if data is None:
            self.skipTest("server zone data is not present")
        self.data = data
        for name in OPEN_ZONES | ARENA_ZONES | INSTANCE_ZONES:
            self.assertTrue((data / "zones" / name).is_dir(), name)

    def test_known_nms_shape_and_order(self):
        rows = gen_nms.load_nms(self.data, only=set(OPEN_ZONES))
        by_id = {row["id"]: row for row in rows}
        self.assertGreater(len(rows), 10)
        self.assertEqual(len(by_id), len(rows))
        keys = ("zone_id", "zone_name", "name", "id", "lmin", "lmax")
        previous = None
        for row in rows:
            for key in keys:
                self.assertIn(key, row)
            self.assertIsInstance(row["zone_id"], int)
            self.assertIsInstance(row["id"], int)
            self.assertIsInstance(row["name"], str)
            self.assertNotIn("_", row["name"])
            self.assertNotIn("_", row["zone_name"])
            self.assertLessEqual(row["lmin"], row["lmax"])
            order = (row["zone_name"].lower(), row["name"].lower(), row["id"])
            if previous is not None:
                self.assertLessEqual(previous, order)
            previous = order
        first = by_id[17215868]
        second = by_id[17215888]
        self.assertEqual(first["name"], "Leaping Lizzy")
        self.assertEqual(second["name"], "Leaping Lizzy")
        self.assertEqual(first["zone_id"], 107)
        self.assertEqual(second["zone_id"], 107)
        self.assertEqual(first["zone_name"], "south gustaberg")
        self.assertEqual(first["lmin"], 10)
        self.assertEqual(first["lmax"], 11)
        emperor = by_id[17199438]
        self.assertEqual(emperor["name"], "Valkurm Emperor")
        self.assertEqual(emperor["zone_id"], 103)
        self.assertEqual(emperor["lmin"], 29)
        self.assertEqual(emperor["lmax"], 30)
        # Abyssea NMs omit level. The server default is 0, 0, and the id is still listed.
        orthrus = by_id[17670552]
        self.assertEqual(orthrus["name"], "Orthrus")
        self.assertEqual(orthrus["lmin"], 0)
        self.assertEqual(orthrus["lmax"], 0)
        self.assertEqual(getattr(gen_nms.load_nms, "missing_level", 0), 0)
        enum_ids = gen_nms.load_zone_enum(self.data)
        self.assertTrue(any(row["zone_id"] == enum_ids["xarcabard"] for row in rows))
        self.assertTrue(any(row["zone_id"] == enum_ids["dynamis_xarcabard"] for row in rows))

    def test_instance_and_arena_zones_are_left_out(self):
        enum_ids = gen_nms.load_zone_enum(self.data)
        rows = gen_nms.load_nms(
            self.data, only=set(OPEN_ZONES | ARENA_ZONES | INSTANCE_ZONES),
        )
        present = {row["zone_id"] for row in rows}
        for name in ARENA_ZONES | INSTANCE_ZONES:
            self.assertNotIn(enum_ids[name], present, name)
        included = gen_nms.load_nms(
            self.data, include_instances=True, only={"nyzul_isle", "horlais_peak"},
        )
        nyzul = enum_ids["nyzul_isle"]
        self.assertTrue(any(
            row["zone_id"] == nyzul and row["name"] == "Leaping Lizzy" for row in included
        ))
        self.assertTrue(any(row["zone_id"] == enum_ids["horlais_peak"] for row in included))

    def test_lua_is_one_line_per_nm(self):
        rows = gen_nms.load_nms(self.data, only={"south_gustaberg"})
        lua = gen_nms.to_lua(rows)
        self.assertIn("name = \"Leaping Lizzy\"", lua)
        for line in lua.splitlines():
            if "name = " in line:
                self.assertTrue(line.endswith(","))
                self.assertNotIn("\n", line)


@unittest.skipUnless(
    os.environ.get("LSB_NM_FULL") == "1",
    "full zone scan is opt-in (LSB_NM_FULL=1)",
)
class FullDataTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if gen_nms.yaml is None:
            raise unittest.SkipTest("PyYAML is not installed")
        data = _real_data()
        if data is None:
            raise unittest.SkipTest("server zone data is not present")
        cls.data = data
        cls.rows = gen_nms.load_nms(data)
        cls.by_id = {row["id"]: row for row in cls.rows}

    def test_shape_and_order(self):
        self.assertGreater(len(self.rows), 100)
        self.assertEqual(len(self.by_id), len(self.rows))
        previous = None
        for row in self.rows:
            self.assertLessEqual(row["lmin"], row["lmax"])
            order = (row["zone_name"].lower(), row["name"].lower(), row["id"])
            if previous is not None:
                self.assertLessEqual(previous, order)
            previous = order
        self.assertEqual(getattr(gen_nms.load_nms, "missing_level", 0), 0)


if __name__ == "__main__":
    unittest.main()
