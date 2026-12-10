-- Unit tests for mods/gmtools/fill.lua and a smoke check of catalog.lua.
-- Run from the repo root: lua tools/test_fill.lua

local here = arg[0]:match("^(.*)/") or "."
package.path = here .. "/../mods/gmtools/?.lua;" .. package.path

local fill = require("fill")
local catalog = require("catalog")

local failed = 0

local function check(cond, msg)
  if not cond then
    failed = failed + 1
    io.stderr:write("FAIL ", msg or "", "\n")
  end
end

local function eq(got, want, msg)
  if got ~= want then
    failed = failed + 1
    io.stderr:write("FAIL ", msg or "", "\n  got:  ", tostring(got), "\n  want: ", tostring(want), "\n")
  end
end

local function fields(cmd)
  return fill.fields_for(cmd)
end

-- Zone: one blob parameter, spaces inside the placeholder.
local zone = { name = "zone", params = "b", usage = "!zone <zone ID or autotranslate phrase>", desc = "" }
local zf = fields(zone)
eq(#zf, 1, "zone field count")
eq(zf[1].label, "zone ID or autotranslate phrase", "zone label")
eq(fill.build_line("zone", zf, { "230" }), "!zone 230", "zone line")
local send = {
  name = "send", params = "b",
  usage = "!send <player to send> <destination player or zone>", desc = "",
}
local send_fields = fields(send)
eq(#send_fields, 1, "send is one field")
eq(send_fields[1].label, "player to send, destination player or zone", "send label")
check(fill.confirm_reason("send", send_fields, { "Bob 230" }, "Me") ~= nil, "send names Bob")
eq(fill.confirm_reason("send", send_fields, { "230" }, "Me"), nil, "send a zone id")
eq(fill.confirm_reason("send", send_fields, { "Me Carol" }, "Me"), nil, "send yourself to Carol")
local send_bob = fill.confirm_reason("send", send_fields, { "Bob Carol" }, "Me")
check(send_bob and send_bob:find("Bob", 1, true) and not send_bob:find("Carol", 1, true),
  "send names the player who is moved")
eq(fill.confirm_reason("zone", zf, { "230" }, "Me"), nil, "zone needs no confirm")

-- setplayerlevel: a blank optional player in front is left off the line.
local level = { name = "setplayerlevel", params = "ss", usage = "!setplayerlevel (player) <level>", desc = "" }
local lf = fields(level)
eq(fill.build_line("setplayerlevel", lf, { "", "75" }), "!setplayerlevel 75", "level on yourself")
local shifted = fill.split_values(level, "75")
eq(shifted[1], "", "own level leaves the player blank")
eq(shifted[2], "75", "own level is the level")
eq(fill.build_line("setplayerlevel", lf, { "Bob", "75" }), "!setplayerlevel Bob 75", "level on Bob")
eq(fill.confirm_reason("setplayerlevel", lf, fill.split_values(level, "75"), "Me"), nil, "own level")
check(fill.confirm_reason("setplayerlevel", lf, fill.split_values(level, "Bob 75"), "Me") ~= nil, "other level")

-- A hole in the middle is refused. Trailing blanks are dropped.
local yell = { name = "yell", params = "ssi", usage = "!yell <ban/unban> (player) <days>", desc = "" }
local yf = fields(yell)
eq(fill.build_line("yell", yf, { "ban", "", "3" }), nil, "yell hole")
eq(fill.build_line("yell", yf, { "ban", "Bob", "" }), "!yell ban Bob", "yell trailing blank")

-- <t> becomes the mob id when the field is a mob id, and a player is refused.
local spawn = {
  name = "spawnmob", params = "iii",
  usage = "!spawnmob <mob ID> (despawntime) (respawntime)", desc = "",
}
local sf = fields(spawn)
local mob = { name = "Rabbit", id = 171234, kind = "mob" }
local filled = fill.resolve(sf, { "<t>", "", "" }, mob, "Me")
eq(filled[1], "171234", "<t> mob id")
eq(fill.build_line("spawnmob", sf, filled), "!spawnmob 171234", "spawn line")
local bad = fill.resolve(sf, { "<t>", "", "" }, { name = "Bob", id = 1, kind = "player" }, "Me")
eq(bad, nil, "player is not a mob id")
local auto = fill.resolve(sf, { "", "", "" }, mob, "Me")
eq(auto[1], "171234", "empty mob id uses the target")

-- <me> and a heal on yourself does not ask, even with something else targeted.
local hp = { name = "hp", params = "is", usage = "!hp <amount> (player)", desc = "" }
local hf = fields(hp)
local healed = fill.resolve(hf, { "500", "<me>" }, nil, "Me")
eq(healed[2], "Me", "<me>")
eq(fill.build_line("hp", hf, healed), "!hp 500 Me", "heal line")
eq(fill.confirm_reason("hp", hf, healed, "Me", { name = "Rabbit", kind = "mob" }), nil, "heal self")
eq(fill.confirm_reason("hp", hf, { "0", "Me" }, "Me", { name = "Rabbit", kind = "mob" }),
  "This sets HP to 0, which kills you.", "hp 0 on yourself")
eq(fill.confirm_reason("hp", hf, { "00", "Me" }, "Me"),
  "This sets HP to 0, which kills you.", "hp 00 is zero")
eq(fill.confirm_reason("hp", hf, { "-0", "Me" }, "Me"),
  "This sets HP to 0, which kills you.", "hp -0 is zero")
eq(fill.confirm_reason("hp", hf, { "0abc", "Me" }, "Me"),
  "This sets HP to 0, which kills you.", "hp 0abc parses as 0")
eq(fill.confirm_reason("hp", hf, { "abc", "Me" }, "Me"),
  "This sets HP to 0, which kills you.", "hp abc stays 0")
eq(fill.confirm_reason("hp", hf, { "+5", "Me" }, "Me"),
  "This sets HP to 0, which kills you.", "hp +5 stays 0")
eq(fill.confirm_reason("hp", hf, { "2147483648", "Me" }, "Me"),
  "This sets HP to 0, which kills you.", "hp overflow stays 0")
eq(fill.confirm_reason("hp", hf, { "0", "" }, "Me", { name = "Rabbit", kind = "mob" }),
  "This sets HP to 0, which kills Rabbit.", "hp 0 names the mob")
eq(fill.confirm_reason("hp", hf, { "0", "Bob" }, "Me"),
  "This sets HP to 0, which kills Bob.", "hp 0 names Bob")
eq(fill.confirm_reason("hp", hf, { "0", "" }, "Me", { name = "Door", kind = "npc" }),
  "This sets HP to 0, which kills you.", "hp 0 ignores an npc cursor")
eq(fill.confirm_reason("hp", hf, { "-1", "Me" }, "Me"), nil, "hp -1 is rejected")
eq(fill.confirm_reason("hp", hf, { "12abc", "Me" }, "Me"), nil, "hp 12abc is 12")
eq(fill.confirm_reason("hp", hf, { "", "" }, "Me"), nil, "hp with no amount")
local mp = { name = "mp", params = "is", usage = "!mp <amount> (player)", desc = "" }
local tp = { name = "tp", params = "is", usage = "!tp <amount> (player)", desc = "" }
eq(fill.confirm_reason("mp", fields(mp), { "0", "Me" }, "Me"), nil, "mp 0 does not kill")
eq(fill.confirm_reason("tp", fields(tp), { "0", "Me" }, "Me"), nil, "tp 0 does not kill")
check(fill.confirm_reason("hp", hf, { "500", "" }, "Me", { name = "Rabbit", kind = "mob" }) ~= nil,
  "blank hp can hit the cursor target")
eq(fill.confirm_reason("hp", hf, { "500", "" }, "Me", { name = "Door", kind = "npc" }), nil,
  "hp ignores an npc cursor")
check(fill.confirm_reason("hp", hf, { "500", "Bob" }, "Me") ~= nil, "hp on Bob")
eq(fill.resolve(hf, { "<t>", "<me>" }, mob, "Me"), nil, "hp amount rejects <t>")
eq(fill.resolve(hf, { "<me>", "Me" }, nil, "Me"), nil, "hp amount rejects <me>")

local mobskill = {
  name = "mobskill", params = "iii",
  usage = "!mobskill <skillID> {mob} {tp}", desc = "",
}
local msf = fields(mobskill)
local msv = fill.resolve(msf, { "100", "<t>", "" }, mob, "Me")
eq(msv[2], "171234", "mobskill <t> is the mob id")
eq(fill.build_line("mobskill", msf, msv), "!mobskill 100 171234", "mobskill line")

local gotoid = { name = "gotoid", params = "i", usage = "!gotoid <mobId|npcId>", desc = "" }
local gidf = fields(gotoid)
check(fill.wants_subject(gidf[1].label), "gotoid is a target")
local gidv = fill.resolve(gidf, { "" }, mob, "Me")
eq(gidv[1], "171234", "blank gotoid uses the target id")
eq(fill.build_line("gotoid", gidf, gidv), "!gotoid 171234", "gotoid line")

-- goto looks someone up. bring moves them.
local goto_cmd = { name = "goto", params = "si", usage = "!goto <player> (forceZone)", desc = "" }
local gf = fields(goto_cmd)
eq(fill.confirm_reason("goto", gf, { "Bob", "" }, "Me"), nil, "goto")
local bring = { name = "bring", params = "si", usage = "!bring <player> (forceZone)", desc = "" }
check(fill.confirm_reason("bring", fields(bring), { "Bob", "" }, "Me") ~= nil, "bring")

-- One string parameter keeps its spaces. A name in that string still asks.
local pos = {
  name = "pos", params = "s",
  usage = "!pos <x> <y> <z> <optional zone> <optional target>", desc = "",
}
local pf = fields(pos)
eq(#pf, 1, "pos is one field")
eq(fill.build_line("pos", pf, { "1 2 3" }), "!pos 1 2 3", "pos line")
eq(fill.confirm_reason("pos", pf, { "1 2 3" }, "Me"), nil, "pos numbers")
check(fill.confirm_reason("pos", pf, { "1 2 3 Bob" }, "Me") ~= nil, "pos other player")

-- The real !pos line is all optional. A blank field prints your position.
-- It must not become the current target's name.
local pos_real = {
  name = "pos", params = "s",
  usage = "!pos (x) (y) (z) (zone ID) (player)", desc = "",
}
local prf = fields(pos_real)
eq(prf[1].optional, true, "pos blob is optional")
local pos_blank = fill.resolve(prf, { "" }, { name = "Bob", id = 1, kind = "player" }, "Me")
eq(pos_blank[1], "", "blank pos stays blank")
eq(fill.build_line("pos", prf, pos_blank), "!pos", "pos with no arguments")
eq(fill.confirm_reason("pos", prf, { "1 2 3" }, "Me"), nil, "real pos numbers")
check(fill.confirm_reason("pos", prf, { "1 2 3 Bob" }, "Me") ~= nil, "real pos names Bob")

-- A joined required string is not filled from the target either.
local send_blank = fill.resolve(send_fields, { "" }, { name = "Bob", id = 1, kind = "player" }, "Me")
eq(send_blank[1], "", "send is not replaced with the target")
eq(fill.resolve(send_fields, { "<t>" }, { name = "Bob", id = 1, kind = "player" }, "Me"), nil,
  "send rejects <t>")

-- {player} is an optional player field, so a name there asks.
local quest = { name = "quest", params = "sss", usage = "!quest <logId> <questId> {player}", desc = "" }
local qf = fields(quest)
eq(qf[3].label, "player", "quest player label")
eq(qf[3].optional, true, "quest player optional")
check(fill.confirm_reason("quest", qf, { "1", "2", "Bob" }, "Me") ~= nil, "quest on Bob")
eq(fill.confirm_reason("quest", qf, { "0", "0", "" }, "Me", { name = "Rabbit", kind = "mob" }), nil,
  "quest mob cursor is you")
check(fill.confirm_reason("quest", qf, { "0", "0", "" }, "Me", { name = "Bob", kind = "player" }) ~= nil,
  "quest player cursor asks")
local gar = { name = "garrison", params = "ss", usage = "!garrison <command> (player)", desc = "" }
local gf_gar = fields(gar)
eq(fill.confirm_reason("garrison", gf_gar, { "start", "" }, "Me", { name = "Bob", kind = "player" }), nil,
  "garrison with no name is you")
check(fill.confirm_reason("garrison", gf_gar, { "start", "Bob" }, "Me") ~= nil, "garrison names Bob")
local pose_cmd = {
  name = "posemannequin", params = "iis",
  usage = "!posemannequin <race> <pose> [target]", desc = "",
}
local posef = fields(pose_cmd)
eq(fill.confirm_reason("posemannequin", posef, { "1", "2", "" }, "Me", { name = "Rabbit", kind = "mob" }), nil,
  "pose blank is you")
eq(fill.confirm_reason("posemannequin", posef, { "1", "2", "Bob" }, "Me"), nil, "pose Bob is still you")

-- "name" is a character. "linkshell name", "skill name" and "lua-file-name" are not.
local release = { name = "release", params = "s", usage = "!release (name)", desc = "" }
local rf = fields(release)
check(fill.confirm_reason("release", rf, { "Bob" }, "Me") ~= nil, "release Bob")
eq(fill.confirm_reason("release", rf, { "" }, "Me"), nil, "release yourself")
local bls = { name = "breaklinkshell", params = "s", usage = "!breaklinkshell <linkshell name>", desc = "" }
local blsf = fields(bls)
local bls_filled = fill.resolve(blsf, { "" }, { name = "Bob", id = 1, kind = "player" }, "Me")
eq(bls_filled[1], "", "linkshell name is not the target")
check(fill.is_destructive("breaklinkshell"), "breaklinkshell")
check(fill.confirm_reason("breaklinkshell", blsf, { "MyShell" }, "Me") ~= nil, "break asks")
local skill = {
  name = "setskill", params = "ssi",
  usage = "!setskill <skill name or ID> <skill level> (player)", desc = "",
}
local skf = fields(skill)
local skv = fill.resolve(skf, { "", "10", "" }, { name = "Bob", id = 1, kind = "player" }, "Me")
eq(skv[1], "", "skill name stays blank")
local reloadq = { name = "reloadquest", params = "s", usage = "!reloadquest <lua-file-name>", desc = "" }
local rqv = fill.resolve(fields(reloadq), { "" }, { name = "Bob", id = 1, kind = "player" }, "Me")
eq(rqv[1], "", "file name stays blank")

-- Destructive names, and the ones that must not be caught by accident.
check(fill.is_destructive("despawnmob"), "despawn")
check(fill.is_destructive("delitem"), "delitem")
check(fill.is_destructive("delallinventory"), "delall")
check(fill.is_destructive("crash"), "crash")
check(fill.is_destructive("jail"), "jail")
check(not fill.is_destructive("reset"), "reset is JA timers")
check(not fill.is_destructive("resetlights"), "resetlights")
check(not fill.is_destructive("additem"), "additem")
check(not fill.is_destructive("spawnmob"), "spawnmob")
check(not fill.is_destructive("model"), "model")
check(not fill.is_destructive("getskill"), "getskill is not a kill")
check(not fill.is_destructive("setskill"), "setskill")
check(not fill.is_destructive("capskill"), "capskill")
check(not fill.is_destructive("mobskill"), "mobskill")
check(not fill.is_destructive("addallweaponskills"), "weaponskills")
check(fill.confirm_reason("crash", {}, {}, "Me") ~= nil, "crash asks")
check(fill.uses_cursor("delallinventory") and fill.uses_cursor("delcontaineritems"), "delete commands use the cursor")
local dai = fields({ name = "delallinventory", params = "s", usage = "!delallinventory (player)", desc = "" })
local bob = { name = "Bob", id = 1, kind = "player" }
local del_bob = fill.confirm_reason("delallinventory", dai, { "" }, "Me", bob)
check(del_bob and del_bob:find("Bob", 1, true) ~= nil, "delall names the cursor")
local del_mob = fill.confirm_reason("delallinventory", dai, { "" }, "Me", { name = "Rabbit", kind = "mob" })
check(del_mob and del_mob:find("Rabbit", 1, true) == nil, "delall mob cursor is your inventory")
check(del_mob ~= nil, "delall still asks")
local del_named = fill.confirm_reason("delallinventory", dai, { "Carol" }, "Me", bob)
check(del_named and del_named:find("Bob", 1, true) == nil, "typed player is not the cursor")
local dci = fields({
  name = "delcontaineritems", params = "is",
  usage = "!delcontaineritems <container> (player)", desc = "",
})
local dci_bob = fill.confirm_reason("delcontaineritems", dci, { "0", "" }, "Me", bob)
check(dci_bob and dci_bob:find("Bob", 1, true) ~= nil, "delcontainer names the cursor")
check(fill.confirm_reason("exec", {}, {}, "Me") ~= nil, "exec with no target")
check(fill.confirm_reason("inject", {}, {}, "Me") ~= nil, "inject with no target")
check(fill.confirm_reason("injectaction", {}, {}, "Me") ~= nil, "injectaction with no target")
local exec_mob = fill.confirm_reason("exec", {}, {}, "Me", { name = "Rabbit", kind = "mob" })
check(exec_mob and exec_mob:find("Rabbit", 1, true) ~= nil, "exec names the cursor")
check(fill.confirm_reason("exec", {}, {}, "Me", { name = "Me", kind = "player" }) ~= nil, "exec on yourself")
local rabbit = { name = "Rabbit", id = 171234, kind = "mob" }
local smf = fields({
  name = "setmobflags", params = "si", usage = "!setmobflags <flags> (mob ID)", desc = "",
})
eq(fill.confirm_reason("setmobflags", smf, { "1", "99999" }, "Me", rabbit), nil,
  "setmobflags id is not the cursor")
check(fill.confirm_reason("setmobflags", smf, { "1", "" }, "Me", rabbit) ~= nil,
  "setmobflags blank uses the cursor")
local dsp = fields({ name = "despawnmob", params = "i", usage = "!despawnmob (mobID)", desc = "" })
local dsp_blank = fill.confirm_reason("despawnmob", dsp, { "" }, "Me", rabbit)
check(dsp_blank and dsp_blank:find("Rabbit", 1, true) ~= nil, "blank despawn names the mob")
local dsp_id = fill.confirm_reason("despawnmob", dsp, { "171234" }, "Me", rabbit)
check(dsp_id and dsp_id:find("Rabbit", 1, true) == nil, "typed despawn id is not the cursor")
check(dsp_id ~= nil, "typed despawn still asks")
check(fill.reads_cursor("hp", hf, { "0", "" }), "blank hp reads the cursor")
check(not fill.reads_cursor("hp", hf, { "0", "Me" }), "named hp does not read the cursor")
check(not fill.reads_cursor("bring", fields(bring), { "Bob", "" }), "bring does not read the cursor")
check(fill.reads_cursor("despawnmob", dsp, { "" }), "blank despawn reads the cursor")
check(not fill.reads_cursor("despawnmob", dsp, { "171234" }), "typed despawn does not")
local execf = fields({ name = "exec", params = "s", usage = "!exec <Lua string>", desc = "" })
check(fill.reads_cursor("exec", execf, { "print(1)" }), "exec always reads the cursor")
local exec_named = fill.confirm_reason("exec", execf, { "print(1)" }, "Me", rabbit)
check(exec_named and exec_named:find("Rabbit", 1, true) ~= nil, "exec still names the cursor")
local sml = fields({ name = "setmoblevel", params = "i", usage = "!setmoblevel <level>", desc = "" })
check(fill.reads_cursor("setmoblevel", sml, { "50" }), "setmoblevel always uses the cursor")
check(fill.confirm_reason("setmoblevel", sml, { "50" }, "Me", rabbit) ~= nil, "setmoblevel names the mob")
local _, space_why = fill.clean_name("Bob Two")
eq(fill.name_error(space_why), "Use a single name, without spaces.", "space message")
local _, bang_why = fill.clean_name("Bob!")
eq(fill.name_error(bang_why), "Use letters, digits and underscores only.", "character message")
local _, missing_why = fill.clean_name("")
eq(fill.name_error(missing_why, "target"), "That target has no name.", "missing target name")
eq(fill.name_error(space_why, "target"),
  "That target's name has a space. A command takes one word.", "target space")
eq(fill.name_error(bang_why, "you"),
  "Your character's name has a character other than a letter, digit or underscore.", "your name")
check(fill.confirm_reason("jail", fields({
  name = "jail", params = "sis", usage = "!jail <target> (cellId) (reason)", desc = "",
}), { "Bob", "", "" }, "Me") ~= nil, "jail asks")

check(fill.uses_cursor("hp") and not fill.uses_cursor("givegil"), "cursor set")
check(fill.is_lookup("getid") and fill.is_lookup("hasitem") and fill.is_lookup("checkquest"), "lookups")
eq(fill.confirm_reason("getid", fields({
  name = "getid", params = "s", usage = "!getid (player)", desc = "",
}), { "Bob" }, "Me"), nil, "get does not ask")

-- Names and items.
eq(fill.clean_name("Bob"), "Bob", "name")
eq(fill.clean_name("Bob Two"), nil, "name space")
eq(fill.clean_name("!crash"), nil, "name bang")
eq(fill.clean_item("Potion+1"), "Potion+1", "item plus")
eq(fill.clean_item("4096"), "4096", "item id")
local item, why = fill.clean_item("Fire Crystal")
eq(item, nil, "item space")
eq(why, "space", "item space reason")
eq(fill.clean_int("75", 1, 99), 75, "level")
eq(fill.clean_int("0", 1, 99), nil, "level low")
eq(fill.clean_int("100", 1, 99), nil, "level high")
eq(fill.clean_int("", 1, 99), nil, "level blank")

-- The generated catalogue agrees with the same rules.
check(type(catalog) == "table" and #catalog > 100, "catalogue size")
local by_name = {}
local destructive = {}
for _, cmd in ipairs(catalog) do
  check(type(cmd.name) == "string" and cmd.name ~= "", "name")
  check(type(cmd.permission) == "number", "permission " .. tostring(cmd.name))
  check(type(cmd.params) == "string", "params " .. tostring(cmd.name))
  check(type(cmd.usage) == "string" and cmd.usage:find("!", 1, true), "usage " .. tostring(cmd.name))
  check(type(cmd.desc) == "string" and cmd.desc ~= "", "desc " .. tostring(cmd.name))
  by_name[cmd.name] = cmd
  if fill.is_destructive(cmd.name) then
    destructive[#destructive + 1] = cmd.name
    local n = cmd.name
    local ok = n:find("despawn", 1, true) or n:find("^del") or n:find("%f[%a]wipe")
      or n:find("%f[%a]kill") or n == "crash" or n == "jail" or n == "breaklinkshell"
    check(ok, "unexpected destructive name " .. n)
  end
end
check(by_name["goto"] and by_name.zone and by_name.additem and by_name.givegil, "expected commands")
check(by_name.addgil == nil, "no addgil")
check(by_name.despawnmob and fill.is_destructive("despawnmob"), "despawn in catalogue")
check(fill.uses_cursor("despawnmob"), "catalogue despawn uses the cursor")
local iaf = fields(by_name.injectaction)
check(fill.reads_cursor("injectaction", iaf, { "1", "2", "0", "0", "0" }),
  "injectaction always reads the cursor")
check(by_name.mission.usage == "!mission <logid> <missionid> (player-name)", "mission usage")
local mf = fields(by_name.mission)
eq(mf[3].label, "player-name", "mission player field")
eq(mf[3].optional, true, "mission player is optional")
check(fill.confirm_reason("mission", mf, { "1", "2", "Bob" }, "Me") ~= nil, "mission on Bob")
eq(fill.confirm_reason("mission", mf, { "1", "2", "" }, "Me"), nil, "mission on yourself")
check(by_name.setlocalvar.usage:find("name or ID", 1, true) ~= nil, "setlocalvar keeps the name field")
check(not by_name.setlocalvar.usage:find("\\", 1, true), "setlocalvar usage has no backslash")
local slf = fields(by_name.setlocalvar)
eq(#slf, 4, "setlocalvar field count")
eq(slf[1].label, "variable name", "setlocalvar variable")
eq(slf[4].label, "name or ID", "setlocalvar who")
check(not fill.wants_subject(slf[3].label), "entity type is not a target")
check(fill.wants_subject(slf[4].label), "name or ID is a target")
check(fill.wants_subject("mob or npc name"), "gotoname is a target")

-- !besieged cs <army> <outcome> (leader). "cs" is a real argument, not a label.
local bes = {
  name = "besieged", params = "sssi",
  usage = "!besieged cs <mamool|troll|undead> <start|win|loss> (leader 0/1)", desc = "",
}
local besf = fields(bes)
eq(#besf, 3, "besieged field count")
eq(besf[1].lead, "cs", "besieged keeps cs")
eq(fill.build_line("besieged", besf, { "mamool", "start", "1" }), "!besieged cs mamool start 1", "besieged line")
eq(fill.build_line("besieged", besf, { "mamool", "start", "" }), "!besieged cs mamool start", "besieged without leader")
local bes_split = fill.split_values(bes, "cs mamool start 1")
eq(bes_split[1], "mamool", "besieged split skips cs")
eq(bes_split[3], "1", "besieged split leader")
check(fill.confirm_reason("setlocalvar", slf, { "hp", "1", "player", "Bob" }, "Me") ~= nil,
  "setlocalvar on Bob")
local sl_blank = fill.resolve(slf, { "", "1", "", "" }, { name = "Bob", id = 1, kind = "player" }, "Me")
eq(sl_blank[1], "", "variable name is not the target")
local sl_mob = fill.resolve(slf, { "hp", "1", "mob", "<t>" }, mob, "Me")
eq(sl_mob[4], "171234", "setlocalvar mob <t> is the id")
local sl_player = fill.resolve(slf, { "hp", "1", "player", "<t>" }, { name = "Bob", id = 1, kind = "player" }, "Me")
eq(sl_player[4], "Bob", "setlocalvar player <t> is the name")

local add = {
  name = "addeffect", params = "ssssss",
  usage = "!addeffect (player) <effect> (power) (duration) (subid) (subPower)", desc = "",
}
local af = fields(add)
eq(fill.build_line("addeffect", af, { "", "poison", "", "", "", "" }), "!addeffect poison", "effect on yourself")
local poison = fill.split_values(add, "poison")
eq(poison[1], "", "poison is not the player")
eq(poison[2], "poison", "poison is the effect")
eq(fill.confirm_reason("addeffect", af, poison, "Me"), nil, "own effect does not ask")
check(fill.confirm_reason("addeffect", af, fill.split_values(add, "Bob poison"), "Me") ~= nil, "effect on Bob")

local status = {
  name = "setmissionstatus", params = "sisi",
  usage = "!setmissionstatus (player) (value) (log ID) (index)", desc = "",
}
eq(fill.build_line("setmissionstatus", fields(status), { "", "5", "12", "" }), nil, "mission status does not shift")
local here = { name = "mobhere", params = "is", usage = "!mobhere (mobID) (noDepop)", desc = "" }
eq(fill.build_line("mobhere", fields(here), { "", "1" }), nil, "mobhere does not shift")
local bes_cat = fields(by_name.besieged)
eq(bes_cat[1].lead, "cs", "catalogue besieged keeps cs")
eq(fill.build_line("besieged", bes_cat, { "mamool", "win", "" }), "!besieged cs mamool win", "catalogue besieged line")
local pose = fields(by_name.posemannequin)
eq(pose[3].label, "target", "mannequin target field")
eq(pose[3].optional, true, "mannequin target optional")
local craft = fields(by_name.getcraftrank)
eq(craft[1].lead, nil, "craft rank is not a literal")
eq(craft[1].label, "craft skill or ID", "craft rank label")

eq(fill.nm_label("Leaping Lizzy", 17215868, true), "Leaping Lizzy (17215868)", "shared nm names the id")
eq(fill.nm_label("Leaping Lizzy", 17215888, true), "Leaping Lizzy (17215888)", "the other id")
eq(fill.nm_label("Valkurm Emperor", 17199438, false), "Valkurm Emperor", "a unique name stays bare")
local SYSTEM = 200
check(fill.server_reply("Mob is already spawned", SYSTEM), "already spawned is the server line")
check(fill.server_reply("Spawned Leaping Lizzy 17215868.", SYSTEM), "spawned line")
check(fill.server_reply("Spawned Leaping Lizzy 17215868", SYSTEM), "spawned line without a period")
check(fill.server_reply("Spawned Leaping Lizzy 17215868 in CLuaInstance(1).", SYSTEM), "instance spawned line")
check(fill.server_reply("Despawned Leaping Lizzy 17215868.", SYSTEM), "despawned line")
check(fill.server_reply("Invalid mob ID.", SYSTEM), "invalid id")
check(fill.server_reply("Invalid mobID", SYSTEM), "instance invalid id")
check(fill.server_reply("Invalid mobID.", SYSTEM), "despawn invalid id")
check(fill.server_reply("You must provide a mob ID.", SYSTEM), "bare spawnmob error")
check(fill.server_reply("You must either provide a mobID or target a mob.", SYSTEM), "bare despawnmob error")
check(fill.server_reply("Invalid despawn time.", SYSTEM), "bad despawn time")
check(fill.server_reply("Invalid respawn time.", SYSTEM), "bad respawn time")
check(not fill.server_reply("You must provide a mob ID. Please.", SYSTEM), "the error is the whole line")
check(not fill.server_reply("Mob is already spawned", 9), "a say of the same words is not the reply")
check(not fill.server_reply("Mob is already spawned"), "a line with no mode is not the reply")
check(not fill.server_reply("Mob is already spawned.", SYSTEM), "the server line has no period")
check(not fill.server_reply("Despawned Leaping Lizzy 17215868", SYSTEM), "despawned line keeps its period")
check(not fill.server_reply("I Spawned Leaping Lizzy 17215868.", SYSTEM), "the line has to start with Spawned")
check(not fill.server_reply("Sent !spawnmob 17215868", SYSTEM), "our own sent line is not the reply")
check(not fill.server_reply("!spawnmob <mob ID> (despawntime) (respawntime)", SYSTEM), "the usage line is not the reply")
check(not fill.server_reply("!despawnmob (mobID)", SYSTEM), "despawn usage is not the reply")

local nm_catalog = require("nm_catalog")
check(type(nm_catalog) == "table" and #nm_catalog > 0, "nm catalogue loads")
local lizzy = 0
local orthrus = false
for _, nm in ipairs(nm_catalog) do
  check(type(nm.zone_id) == "number" and type(nm.id) == "number", "nm ids are numbers")
  check(type(nm.name) == "string" and nm.name ~= "", "nm names are strings")
  check(type(nm.zone_name) == "string" and nm.zone_name ~= "", "zone names are strings")
  check(nm.lmin <= nm.lmax, "level range")
  if nm.name == "Leaping Lizzy" and nm.zone_id == 107 then
    lizzy = lizzy + 1
  end
  if nm.id == 17670552 then
    orthrus = nm.name == "Orthrus" and nm.lmin == 0 and nm.lmax == 0
  end
end
eq(lizzy, 2, "both Leaping Lizzy spawns")
check(orthrus, "a spawn with no level is still listed")

if failed > 0 then
  io.stderr:write(failed, " failed\n")
  os.exit(1)
end
print("fill tests ok, " .. #catalog .. " commands, " .. #destructive .. " destructive, " .. #nm_catalog .. " nms")
