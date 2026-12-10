#!/usr/bin/env python3
"""Tests for tools/gen_catalog.py, including the real command scripts."""

from __future__ import annotations

import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import gen_catalog  # noqa: E402

REAL = Path(os.environ.get("LSB_COMMANDS", "../server/scripts/commands"))

GOTO = """
-----------------------------------
-- func: goto
-- desc: Goes to the target player.
-----------------------------------
commandObj.cmdprops =
{
    permission = 1,
    parameters = 'si'
}
player:printToPlayer('!goto <player> (forceZone)')
"""

JAIL = """
-- func: jail
-- desc: Sends the target player to jail.
commandObj.cmdprops = {
    permission = 1,
    parameters = "sis"
}
commandObj.onTrigger = function(player, target, cellId, reason)
end
"""

RESET = """
-- func: reset
-- desc: If no name is specified, resets your own JA timers.
-- If a player name is specified, resets all of that players JA timers.
commandObj.cmdprops =
{
    permission = 1,
    parameters = 's',
}
player:printToPlayer('!reset (player)')
"""

QUOTES = '''
-- desc: Says "hello" to a player.
commandObj.cmdprops = { permission = 2, parameters = "s" }
'''


DESC_CASE = """
-- Func: getlocalvars
-- Desc: Gets all local vars of a target
commandObj.cmdprops = { permission = 1, parameters = '' }
"""

BANG_FUNC = """
-- func: !checkinteraction (handlerName)
-- desc:
commandObj.cmdprops = { permission = 5, parameters = 's' }
"""

ESCAPED = r"""
commandObj.cmdprops = { permission = 3, parameters = 'siss' }
player:printToPlayer('!setlocalvar <variable name> <value> { \'player\', \'mob\', or \'npc\' } { name or ID }')
"""

FOREIGN = """
commandObj.cmdprops = { permission = 1, parameters = 'sss' }
player:printToPlayer('!quest <logId> <missionId> {player}')
commandObj.onTrigger = function(player, logId, missionId, target)
end
"""

MISSION_FUNC = """
-- func: mission <logid> <missionid> optional <player-name>, logid and mission ids work by numbers or string.format
commandObj.cmdprops = { permission = 1, parameters = 'sss' }
commandObj.onTrigger = function(player, logId, missionId, target)
end
"""


class ParseTests(unittest.TestCase):
    def test_goto_shape(self):
        entry = gen_catalog.parse_command(GOTO, "goto")
        self.assertEqual(entry["name"], "goto")
        self.assertEqual(entry["permission"], 1)
        self.assertEqual(entry["params"], "si")
        self.assertEqual(entry["usage"], "!goto <player> (forceZone)")
        self.assertIn("target", entry["desc"].lower())

    def test_signature_usage_when_the_file_has_none(self):
        entry = gen_catalog.parse_command(JAIL, "jail")
        self.assertEqual(entry["usage"], "!jail <target> (cellId) (reason)")
        self.assertIn("jail", entry["desc"].lower())

    def test_desc_continuation_and_trailing_comma(self):
        entry = gen_catalog.parse_command(RESET, "reset")
        self.assertIn("JA timers", entry["desc"])
        self.assertIn("player name", entry["desc"])
        self.assertEqual(entry["params"], "s")
        self.assertEqual(entry["usage"], "!reset (player)")

    def test_quotes_in_description_round_trip(self):
        entry = gen_catalog.parse_command(QUOTES, "hello")
        lua = gen_catalog.to_lua([entry])
        self.assertIn('\\"hello\\"', lua)
        self.assertEqual(entry["permission"], 2)

    def test_desc_and_func_are_case_insensitive(self):
        entry = gen_catalog.parse_command(DESC_CASE, "getlocalvars")
        self.assertEqual(entry["desc"], "Gets all local vars of a target")
        self.assertEqual(entry["usage"], "!getlocalvars")

    def test_func_line_may_start_with_a_bang(self):
        entry = gen_catalog.parse_command(BANG_FUNC, "checkinteraction")
        self.assertEqual(entry["usage"], "!checkinteraction (handlerName)")
        self.assertIn("checkinteraction", entry["desc"])

    def test_escaped_quotes_stay_inside_the_usage(self):
        entry = gen_catalog.parse_command(ESCAPED, "setlocalvar")
        self.assertIn("{ name or ID }", entry["usage"])
        self.assertIn("'player'", entry["usage"])
        self.assertNotIn("\\", entry["usage"])

    def test_a_different_commands_line_is_not_the_usage(self):
        entry = gen_catalog.parse_command(FOREIGN, "mission")
        self.assertTrue(entry["usage"].startswith("!mission"))
        self.assertNotIn("!quest", entry["usage"])
        self.assertIn("target", entry["usage"])

    def test_func_prose_is_not_part_of_the_usage(self):
        entry = gen_catalog.parse_command(MISSION_FUNC, "mission")
        self.assertEqual(entry["usage"], "!mission <logid> <missionid> (player-name)")

    def test_missing_cmdprops(self):
        with self.assertRaises(gen_catalog.CatalogError):
            gen_catalog.parse_command("-- desc: no\n", "nope")

    def test_directory_round_trip(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "zeta.lua").write_text(JAIL, encoding="utf-8")
            (root / "alpha.lua").write_text(GOTO, encoding="utf-8")
            entries = gen_catalog.load_commands(root)
            self.assertEqual([e["name"] for e in entries], ["alpha", "zeta"])
            lua = gen_catalog.to_lua(entries)
            self.assertTrue(lua.startswith("-- Generated"))
            self.assertIn("name = \"alpha\"", lua)


class RealCommandsTests(unittest.TestCase):
    def setUp(self):
        if not REAL.is_dir():
            self.skipTest("server command scripts are not present")
        self.entries = gen_catalog.load_commands(REAL)
        self.by_name = {e["name"]: e for e in self.entries}

    def test_one_entry_per_file(self):
        files = list(REAL.glob("*.lua"))
        self.assertEqual(len(self.entries), len(files))
        self.assertEqual(len(self.by_name), len(self.entries))

    def test_known_commands(self):
        goto = self.by_name["goto"]
        self.assertEqual(goto["permission"], 1)
        self.assertEqual(goto["params"], "si")
        self.assertIn("player", goto["usage"])

        zone = self.by_name["zone"]
        self.assertEqual(zone["params"], "b")
        self.assertIn("zone", zone["usage"])

        additem = self.by_name["additem"]
        self.assertTrue(additem["params"].startswith("s"))
        self.assertIn("item", additem["desc"].lower())

        self.assertNotIn("addgil", self.by_name)
        self.assertEqual(self.by_name["givegil"]["params"], "is")
        self.assertEqual(self.by_name["togglegm"]["params"], "")
        self.assertIn("player", self.by_name["setplayerlevel"]["usage"])
        self.assertIn("level", self.by_name["setplayerlevel"]["usage"])
        for name in (
            "bring", "changejob", "hp", "raise", "hide", "spawnmob", "despawnmob",
        ):
            self.assertIn(name, self.by_name)

        jail = self.by_name["jail"]
        self.assertTrue("target" in jail["usage"] or "player" in jail["usage"])
        self.assertIn("target", self.by_name["pardon"]["usage"])
        self.assertIn("tier", self.by_name["godmode"]["usage"])
        self.assertEqual(
            self.by_name["mission"]["usage"],
            "!mission <logid> <missionid> (player-name)",
        )
        self.assertIn("name or ID", self.by_name["setlocalvar"]["usage"])
        self.assertNotIn("\\", self.by_name["setlocalvar"]["usage"])
        self.assertNotIn("\\", self.by_name["checkvar"]["usage"])
        self.assertNotIn("\\", self.by_name["checklocalvar"]["usage"])

    def test_usage_starts_with_this_command(self):
        for entry in self.entries:
            self.assertTrue(
                entry["usage"].lower().startswith("!" + entry["name"].lower()),
                entry["name"] + " usage is " + entry["usage"],
            )

    def test_lua_is_loadable(self):
        lua = gen_catalog.to_lua(self.entries)
        # A quote or newline that broke out of a string would leave a raw line break
        # inside a quoted field. Every string we emit is a single source line.
        for line in lua.splitlines():
            if "desc = " in line or "usage = " in line:
                self.assertTrue(line.endswith(","))


if __name__ == "__main__":
    unittest.main()
