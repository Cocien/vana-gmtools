# GM Tools

A vana-client mod that puts the server's `!` commands in a window: quick actions, a searchable catalogue, a pin bar and the last 20 commands you sent.

The window is built with the client's own controls, so it follows the classic interface and the modern one.

## Install

Copy the folder `mods/gmtools` into the client's mods folder:

| System | Mods folder |
| --- | --- |
| Linux | `~/.local/share/vana-client/mods` |
| Windows | `%APPDATA%\vana-client\mods` |

The result is `mods/gmtools/mod.toml`, `init.lua`, `fill.lua`, `catalog.lua` and `nm_catalog.lua`.

In game, open Config → Settings → Mods and switch **GM Tools** on. Then:

```
/lua load gmtools
/lua grant gmtools actions
```

`actions` is required because a `!` line is sent with `commands.run`, and a line that does not start with `//` is a game action. On the modern interface the switch is on the mod's Permissions tab. On the classic interface it is on the mod's Extras page. `/lua grant` does the same thing. If that grant is missing, the status line says `GM Tools needs permission: /lua grant gmtools actions` and the click does not raise an error.

`/gm` opens the window. `/gm` again closes it. While you are changing the files, `/lua watch gmtools` reloads the mod on each save.

## What the window does

The line at the top is your current target. Nothing is sent until you click a button, click a zone, or press Run. Each line is sent as `/say`, so it still runs when the chat line is in tell mode.

**Travel.** Type a player or bot name, or leave it blank to use your target. **Go to** sends `!goto`. **Bring** sends `!bring` and asks first, because it moves someone else. The zone list is every zone name the client knows (`res.zone`, ids 0 through 399). The search box filters by name or id. Choosing a row sends `!zone` with that zone's id. `!zone` is the server's warp command. There is no separate zone command.

**Self.** **Set my level** sends `!setplayerlevel` for you (1 to 99). **Change my job** sends `!changejob` with the job you picked, and the level only when that box is filled. **Heal** sends `!hp` for your own maximum HP, on your name, so a targeted mob is not healed instead. **Raise** sends `!raise 3` on you. **GM icon** is `!togglegm`. **Hide** is `!hide`.

**Spawn.** **Spawn** needs a mob id typed in. It does not use your target: `!spawnmob` requires an id. **Despawn** uses that id, or your target when the box is blank and the target is a mob, and asks first. **Add item** sends `!additem`. Use an item id, or a one-word name: the server splits the line on spaces, so `Fire Crystal` will not work. **Add gil** sends `!givegil`. This server has no `!addgil`.

**NMs.** The zone list starts on the zone you are in. **All zones** shows the rest. The search box matches a name or a mob id. Each spawn id is its own row, so a name with two ids is listed twice, with the id in the name: `Leaping Lizzy (17215868)`. **Spawn** sends `!spawnmob` for that id. **Go there** sends `!zone` when that NM is in another zone. **Despawn** sends `!despawnmob` and asks first. If the server says the mob is already spawned, that line is shown in the status. The mod does not guess. **Pin** puts a spawn button on the GM bar, in the same eight slots as a pinned command. **Unpin** takes it off. Instance zones are not in the list, and neither are arenas whose NMs are all battlefield mobs.

**Commands.** Search matches the name, the usage line and the description. Enter on a row opens it: the usage, the GM level the server requires, one field per parameter, and Run. `<t>` in a field becomes your target (a mob id when the field is a mob id). `<me>` becomes your name. An empty required player, mob or target field is filled from your target when that fits. **Pin** and **Unpin** keep up to 8 commands or NM spawns on the GM bar. The bar is a small window that stays up. A pin with no parameters runs on a click (and still asks when the command is dangerous). A pin that takes parameters opens the form.

**History.** The last 20 distinct lines, newest first, saved for this character. **Run again** sends that line and asks again when it should. **Clear** drops the list.

Commands that despawn, delete, jail or crash the server ask before they send. So do `!exec`, `!inject` and `!injectaction`, a line that names another player, `!hp 0` (and any amount the server reads as 0, which kills, including on yourself), and a command such as `!hp` that would fall through to your current target when the player field is blank. A delete that would hit the cursor names that target. If the line still depends on your target and that target changes while the question is open, the line is cancelled. Go to, and the `get` / `has` / `check` commands, do not ask: they do not change the other person.

Each command shows the GM level from the server script (`permission`). The client has no field for your GM level, so nothing is greyed out. Rows that need level 4 or higher are marked in a warmer colour.

Pins and history are stored with the mod's per-character storage.

## Regenerate the catalogue

`catalog.lua` is generated. Do not edit it. After the server's `scripts/commands` changes, from this repo:

```
python3 tools/gen_catalog.py --commands /path/to/server/scripts/commands --out mods/gmtools/catalog.lua
```

The default `--commands` path is `../server/scripts/commands` (an LSB server checkout next to this one), or set `LSB_COMMANDS`. Then `/lua reload gmtools`, or copy the new `catalog.lua` into the installed mod folder and reload.

`python3 tools/test_catalog.py` checks the command generator. `python3 tools/test_nms.py` checks the NM generator. `lua tools/test_fill.lua` checks parameter filling and that both catalogues load. They do not start the client.

## Regenerate the NM list

`nm_catalog.lua` is generated. Do not edit it. After the server's `data/zones` changes, from this repo:

```
python3 tools/gen_nms.py --data /path/to/server/data --out mods/gmtools/nm_catalog.lua
```

The default `--data` path is `../server/data` (an LSB checkout next to this one), or set `LSB_DATA`. The script reads `enums/zone.yaml` for zone ids and each zone's `mobs.yaml` and `zone.yaml`. An NM is a template whose type contains `notorious`. Every spawn id of that template is one row. A level the file leaves out is stored as 0 to 0, which is the server's default. A zone whose `zone.yaml` type is `instanced` is left out: `!spawnmob` there needs the instance you are in. This server does not mark arenas with a zone type. A zone is also left out when every one of its notorious templates includes `battlefield` (Horlais Peak, Waughroon Shrine, and the other battlefields). An open zone that also has an ordinary NM is kept. `--include-instances` puts the left-out zones back. Then `/lua reload gmtools`, or copy the new `nm_catalog.lua` into the installed mod folder and reload.

## License

GM Tools is free software under the [GNU General Public License, version 3](LICENSE).

The command catalogue (`mods/gmtools/catalog.lua`) and the NM list (`mods/gmtools/nm_catalog.lua`) are generated from
[LandSandBoat](https://github.com/LandSandBoat/server), which is licensed under the GPL v3, so the mod as a whole is
distributed under the same license. [vana-client](https://github.com/arusiasotto/vana-client), which loads the mod,
is MIT licensed.
