-- GM tools. /gm only opens or closes the window.
-- commands.run runs from a button, a zone row, or the confirm prompt.
-- Lines go out as /say, so a tell-mode chat line cannot swallow them.

local fill = require("fill")
local catalog = require("catalog")
local nm_catalog = require("nm_catalog")

local MAX_PINS = 8
local MAX_HISTORY = 20
local ZONE_LAST = 399

local JOB_FALLBACK = {
  "WAR", "MNK", "WHM", "BLM", "RDM", "THF",
  "PLD", "DRK", "BST", "BRD", "RNG", "SAM",
  "NIN", "DRG", "SMN", "BLU", "COR", "PUP",
  "DNC", "SCH", "GEO", "RUN",
}

local function job_names()
  local items = {}
  for id = 1, 22 do
    local name = res.job(id)
    if type(name) == "string" and name:match("^[%u%d]+$") then
      items[id] = name
    else
      items[id] = JOB_FALLBACK[id]
    end
  end
  return items
end

local jobs = job_names()

local by_name = {}
for _, cmd in ipairs(catalog) do
  by_name[cmd.name] = cmd
end

local nm_by_id = {}
local nm_name_count = {}
local nm_zone_ids = {}
local nm_zone_name = {}
for _, nm in ipairs(nm_catalog) do
  nm_name_count[nm.name] = (nm_name_count[nm.name] or 0) + 1
end
for _, nm in ipairs(nm_catalog) do
  nm.label = fill.nm_label(nm.name, nm.id, nm_name_count[nm.name] > 1)
  if not nm_by_id[nm.id] then
    nm_by_id[nm.id] = nm
  end
  if not nm_zone_name[nm.zone_id] then
    nm_zone_name[nm.zone_id] = nm.zone_name
    nm_zone_ids[#nm_zone_ids + 1] = nm.zone_id
  end
end

local nm_zone_order = {}
local nm_zone_caption = {}
local shown_nms = {}
local watch_reply = false
local watch_timer = nil
local pending_reply = nil
local reply_poll = nil

local zones = {}
local zones_ready = false
local zones_notice = false
local shown_zones = {}
local shown_cmds = {}
local shown_hist = {}

local run_cmd
local run_fields
local run_has_t

local function notify(text)
  chat.add(text)
  ui.update("gm", "status", { text = text })
end

local function load_list(key, accept)
  local src = storage.character[key]
  local out = {}
  if type(src) ~= "table" then return out end
  for _, value in ipairs(src) do
    if accept(value) then
      out[#out + 1] = value
    end
  end
  return out
end

local function valid_nm_pin(pin)
  return type(pin) == "table" and pin.kind == "nm"
    and type(pin.id) == "number" and pin.id >= 1 and pin.id % 1 == 0
end

local function pin_list()
  return load_list("pins", function(value)
    if type(value) == "string" then
      return value:match("^[%w_]+$") ~= nil
    end
    return valid_nm_pin(value)
  end)
end

local function load_history()
  local out = load_list("history", function(line)
    return type(line) == "string" and line:match("^![%w_]+") ~= nil
  end)
  while #out > MAX_HISTORY do
    table.remove(out)
  end
  return out
end

local function is_pinned(name)
  for _, pinned in ipairs(pin_list()) do
    if pinned == name then return true end
  end
  return false
end

local function pin_caption(pin)
  if type(pin) == "string" then return pin end
  local nm = nm_by_id[pin.id]
  if nm then return nm.label end
  return "NM " .. pin.id
end

local refresh_hist
local rebuild_bar

local function remember(line)
  local out = { line }
  for _, old in ipairs(load_history()) do
    if old ~= line and #out < MAX_HISTORY then
      out[#out + 1] = old
    end
  end
  storage.character.history = out
  storage.save()
  refresh_hist()
end

local function same_target(a, b)
  if not a and not b then return true end
  if not a or not b then return false end
  return a.id == b.id and a.kind == b.kind and a.name == b.name
end

local NEED_ACTIONS = "GM Tools needs permission: /lua grant gmtools actions"
local NEED_AUTOMATION = "GM Tools needs permission: /lua grant gmtools automation"

-- commands.md: the grant error, and the error when a game action runs from
-- a timer or an event (actions is not enough there).
local function permission_denied(err)
  local msg = tostring(err)
  if msg:find("outside the player's input", 1, true)
      and msg:find("automation permission", 1, true) then
    return NEED_AUTOMATION
  end
  if msg:find("actions", 1, true)
      and msg:find("permission", 1, true)
      and msg:find("grant", 1, true) then
    return NEED_ACTIONS
  end
  return nil
end

local function stop_reply_poll()
  local id = reply_poll
  reply_poll = nil
  if id then timer.cancel(id) end
end

local function apply_pending_reply()
  local text = pending_reply
  if not text then return false end
  pending_reply = nil
  -- The line is already in the chat log. The status is the only copy we add.
  pcall(ui.update, "gm", "status", { text = text })
  return true
end

local function arm_reply_watch()
  watch_reply = true
  pending_reply = nil
  if watch_timer then
    timer.cancel(watch_timer)
    watch_timer = nil
  end
  stop_reply_poll()
  -- The server's printToPlayer arrives after this frame. Drop the watch
  -- if nothing matching comes back, so a later system line is not ours.
  watch_timer = timer.after(8, function()
    watch_reply = false
    watch_timer = nil
    apply_pending_reply()
    stop_reply_poll()
  end)
  -- filters.chat runs outside the mod phase, so it only stashes the line.
  -- This poll applies it on a later mod phase.
  reply_poll = timer.every(0.05, function()
    if not pending_reply then return end
    watch_reply = false
    if watch_timer then
      timer.cancel(watch_timer)
      watch_timer = nil
    end
    apply_pending_reply()
    stop_reply_poll()
  end)
end

local function commit(line)
  if type(line) ~= "string" or not line:match("^![%w_]+") then
    notify("Not sending that.")
    return
  end
  -- commands.md: plain text is said in the current chat mode, so a bare
  -- ! line typed while the chat line is a tell would go out as a tell.
  -- /say is a game command (filters.md uses it that way). commands.run
  -- runs it as if it had been typed, which says the rest of the line.
  -- A missing actions grant raises, and so does a send from outside the
  -- player's input. Catch both: 20 errors suspend the mod.
  local ok, err = pcall(commands.run, "/say " .. line)
  if not ok then
    local denied = permission_denied(err)
    if denied then
      notify(denied)
      return
    end
    error(err)
  end
  remember(line)
  notify("Sent " .. line)
  -- !despawnmob with no id despawns the cursor target. Match the command
  -- name, so a bare line is watched and a longer name is not.
  local sent = line:match("^!([%w_]+)")
  if sent == "spawnmob" or sent == "despawnmob" then
    arm_reply_watch()
  end
end

local function current_target()
  local t = game.target()
  if not t or t.me then return nil end
  return { name = t.name, id = t.id, kind = t.kind, me = false }
end

local function send_line(line)
  local name, rest = line:match("^!([%w_]+)%s*(.*)$")
  if not name then
    notify("Not a GM command.")
    return
  end
  local cmd = by_name[name]
  if not cmd then
    notify("Unknown command !" .. name)
    return
  end
  local fields = fill.fields_for(cmd)
  local values = fill.split_values(cmd, rest)
  local me = game.player().name
  local target = current_target()
  local reason = fill.confirm_reason(name, fields, values, me, target)
  if reason then
    -- Only a line the server will still resolve from the cursor can go stale.
    local watch = fill.reads_cursor(name, fields, values)
    ui.prompt(reason .. " " .. line, { "Run", "Cancel" }, function(choice)
      if choice ~= 1 then return end
      if watch and not same_target(target, current_target()) then
        notify("Cancelled. Your target changed.")
        return
      end
      commit(line)
    end)
  else
    commit(line)
  end
end

local function ensure_zones()
  if zones_ready then return true end
  local found = {}
  for id = 0, ZONE_LAST do
    local name = res.zone(id)
    if type(name) == "string" and name ~= "" then
      found[#found + 1] = { id = id, name = name }
    end
  end
  if #found == 0 then return false end
  table.sort(found, function(a, b)
    if a.name == b.name then return a.id < b.id end
    return a.name < b.name
  end)
  zones = found
  zones_ready = true
  return true
end

local function refresh_target(entity)
  local text
  if not entity or entity.me then
    text = "Target: (none)"
  else
    text = ("Target: %s  [%s]  id %d"):format(entity.name, entity.kind, entity.id)
  end
  ui.update("gm", "target", { text = text })
end

local function refresh_zones()
  if not ensure_zones() then
    shown_zones = {}
    ui.update("gm", "zones", { rows = {}, at = 1 })
    if not zones_notice then
      ui.update("gm", "status", { text = "Zone names are not available yet." })
      zones_notice = true
    end
    return
  end
  if zones_notice then
    local status = ui.get("gm", "status")
    if status and status.text == "Zone names are not available yet." then
      ui.update("gm", "status", { text = "Ready." })
    end
    zones_notice = false
  end
  local query = ""
  local got = ui.get("gm", "zoneq")
  if got and got.text then query = got.text:lower() end
  shown_zones = {}
  local rows = {}
  for _, zone in ipairs(zones) do
    local id_text = tostring(zone.id)
    if query == "" or zone.name:lower():find(query, 1, true) or id_text:find(query, 1, true) then
      shown_zones[#shown_zones + 1] = zone
      rows[#rows + 1] = { zone.name, id_text }
    end
  end
  ui.update("gm", "zones", { rows = rows, at = 1 })
end

local function refresh_cmds()
  local query = ""
  local got = ui.get("gm", "find")
  if got and got.text then query = got.text:lower() end
  shown_cmds = {}
  local rows = {}
  for _, cmd in ipairs(catalog) do
    local blob = (cmd.name .. " " .. cmd.usage .. " " .. cmd.desc):lower()
    if query == "" or blob:find(query, 1, true) then
      shown_cmds[#shown_cmds + 1] = cmd
      local row = { cmd.name, tostring(cmd.permission) }
      if cmd.permission >= 4 then
        row.colour = { 220, 120, 80 }
      end
      rows[#rows + 1] = row
    end
  end
  ui.update("gm", "cmds", { rows = rows, at = 1 })
end

refresh_hist = function()
  shown_hist = load_history()
  local rows = {}
  for _, line in ipairs(shown_hist) do
    rows[#rows + 1] = line
  end
  ui.update("gm", "hist", { rows = rows, at = 1 })
end

local function save_pins(list)
  local out = {}
  for i = 1, math.min(#list, MAX_PINS) do
    out[i] = list[i]
  end
  storage.character.pins = out
  storage.save()
  rebuild_bar()
end

local function toggle_pin(name)
  local list = pin_list()
  for i, pinned in ipairs(list) do
    if pinned == name then
      table.remove(list, i)
      save_pins(list)
      notify("Unpinned !" .. name)
      return
    end
  end
  if #list >= MAX_PINS then
    notify("The bar holds " .. MAX_PINS .. " pins. Unpin one first.")
    return
  end
  list[#list + 1] = name
  save_pins(list)
  notify("Pinned !" .. name)
end

local function selected_cmd()
  local at = ui.get("gm", "cmds").at or 1
  return shown_cmds[at]
end

local function who_or_target()
  local raw = ui.get("gm", "who").text or ""
  local typed, why = fill.clean_name(raw)
  if typed then return typed end
  if raw:find("%S") then
    return nil, fill.name_error(why)
  end
  local target = current_target()
  if not target then
    return nil, "Type a name, or target a player or bot."
  end
  if target.kind ~= "player" then
    return nil, "Target a player or bot, or type the name."
  end
  local name, why_name = fill.clean_name(target.name or "")
  if not name then
    return nil, fill.name_error(why_name, "target")
  end
  return name
end

local function level_text()
  local got = ui.get("gm", "level")
  return (got and got.text) or ""
end

local function on_travel(index)
  local name, err = who_or_target()
  if not name then
    notify(err)
    return
  end
  if index == 1 then
    send_line("!goto " .. name)
  else
    send_line("!bring " .. name)
  end
end

local function on_job(index)
  if index == 1 then
    local level = fill.clean_int(level_text(), 1, 99)
    if not level then
      notify("Enter a level from 1 to 99.")
      return
    end
    send_line("!setplayerlevel " .. level)
    return
  end
  local at = ui.get("gm", "job").at or 1
  local job = jobs[at]
  if not job then
    notify("Pick a job.")
    return
  end
  local raw = level_text()
  local line = "!changejob " .. job
  if raw:find("%S") then
    local level = fill.clean_int(raw, 1, 99)
    if not level then
      notify("Enter a level from 1 to 99, or clear the level.")
      return
    end
    line = line .. " " .. level
  end
  send_line(line)
end

local function on_self(index)
  local me, why = fill.clean_name(game.player().name or "")
  if not me then
    notify(fill.name_error(why, "you"))
    return
  end
  if index == 1 then
    local amount = game.player().hp_max
    if type(amount) ~= "number" or amount < 1 then
      amount = 9999
    else
      amount = math.floor(amount)
    end
    send_line("!hp " .. amount .. " " .. me)
  elseif index == 2 then
    send_line("!raise 3 " .. me)
  elseif index == 3 then
    send_line("!togglegm")
  else
    send_line("!hide")
  end
end

local function typed_mob_id()
  local raw = ui.get("gm", "mob").text or ""
  if not raw:find("%S") then return nil end
  local id = fill.clean_int(raw, 1, 4294967295)
  if not id then
    return nil, "Mob id should be a number."
  end
  return tostring(id)
end

local function on_mob(index)
  local id, err = typed_mob_id()
  if err then
    notify(err)
    return
  end
  if index == 1 then
    if not id then
      notify("Enter a mob id. Spawn does not use your target.")
      return
    end
    send_line("!spawnmob " .. id)
    return
  end
  if not id then
    local target = current_target()
    if not target or target.kind ~= "mob" then
      notify("Enter a mob id, or target a mob to despawn.")
      return
    end
    id = tostring(target.id)
  end
  send_line("!despawnmob " .. id)
end

local function on_item()
  local item, why = fill.clean_item(ui.get("gm", "item").text or "")
  if not item then
    if why == "space" then
      notify("Use one word or the item id. The server splits the command on spaces.")
    else
      notify("Enter an item name or id.")
    end
    return
  end
  local raw = ui.get("gm", "qty").text or ""
  local qty = 1
  if raw:find("%S") then
    qty = fill.clean_int(raw, 1, 9999)
    if not qty then
      notify("Quantity should be from 1 to 9999.")
      return
    end
  end
  send_line("!additem " .. item .. " " .. qty)
end

local function on_gil()
  local amount = fill.clean_int(ui.get("gm", "gil").text or "", 1, 99999999)
  if not amount then
    notify("Enter gil from 1 to 99999999. This server has !givegil, not !addgil.")
    return
  end
  send_line("!givegil " .. amount)
end

local function warp_to(index)
  local zone = shown_zones[index]
  if not zone then
    notify("Pick a zone.")
    return
  end
  send_line("!zone " .. zone.id)
end

local function open_run(cmd)
  run_cmd = cmd
  run_fields = fill.fields_for(cmd)
  local elements = {
    { type = "text", id = "desc", text = cmd.desc },
    { type = "text", id = "usage", text = cmd.usage },
    {
      type = "text", id = "perm", dim = true,
      text = "Needs GM level " .. cmd.permission
        .. ". The client does not report your GM level.",
    },
  }
  run_has_t = false
  for i, field in ipairs(run_fields) do
    if fill.wants_subject(field.label) and not field.blob then run_has_t = true end
    local optional = field.optional and " (optional)" or ""
    local max = (field.kind == "b" or field.kind == "s") and 1024 or 128
    elements[#elements + 1] = {
      type = "input", id = "p" .. i, label = field.label .. optional,
      text = "", max = max,
      tip = "Type <t> for your target, or <me> for yourself.",
    }
  end
  local pin_label = is_pinned(cmd.name) and "Unpin" or "Pin"
  local buttons = run_has_t
    and { "Run", "Use <t>", pin_label, "Close" }
    or { "Run", pin_label, "Close" }
  elements[#elements + 1] = { type = "buttons", id = "act", items = buttons }
  ui.window("gmrun", {
    title = "!" .. cmd.name,
    width = 440,
    help = "Run sends the line as /say. Destructive commands, !hp 0, exec, inject, and commands that change another player ask first.",
    elements = elements,
  })
  ui.open("gmrun")
end

local function use_t()
  for i, field in ipairs(run_fields) do
    if fill.wants_subject(field.label) and not field.blob then
      ui.update("gmrun", "p" .. i, { text = "<t>" })
      notify("<t> will use your target for " .. field.label .. ".")
      return
    end
  end
  notify("This command has no target field.")
end

local function run_open_command()
  if not run_cmd then return end
  local values = {}
  for i = 1, #run_fields do
    local got = ui.get("gmrun", "p" .. i)
    values[i] = got and got.text or ""
  end
  local me = game.player()
  local resolved, err = fill.resolve(run_fields, values, current_target(), me.name)
  if not resolved then
    notify(err)
    return
  end
  local line, err2 = fill.build_line(run_cmd.name, run_fields, resolved)
  if not line then
    notify(err2)
    return
  end
  send_line(line)
end

local function on_run(_, e)
  if e.kind ~= "press" or e.id ~= "act" or not run_cmd then return end
  local action
  if run_has_t then
    action = ({ "run", "t", "pin", "close" })[e.index]
  else
    action = ({ "run", "pin", "close" })[e.index]
  end
  if action == "run" then
    run_open_command()
  elseif action == "t" then
    use_t()
  elseif action == "pin" then
    toggle_pin(run_cmd.name)
    local pin_label = is_pinned(run_cmd.name) and "Unpin" or "Pin"
    local buttons = run_has_t
      and { "Run", "Use <t>", pin_label, "Close" }
      or { "Run", pin_label, "Close" }
    ui.update("gmrun", "act", { items = buttons })
  elseif action == "close" then
    ui.close("gmrun")
  end
end

local function on_bar(_, e)
  if e.kind ~= "press" or e.id ~= "pins" then return end
  local pin = pin_list()[e.index]
  if not pin then return end
  if type(pin) == "table" then
    send_line("!spawnmob " .. pin.id)
    return
  end
  local cmd = by_name[pin]
  if not cmd then
    notify("Pinned command " .. pin .. " is not in the catalogue.")
    return
  end
  if #fill.fields_for(cmd) == 0 then
    send_line("!" .. cmd.name)
  else
    open_run(cmd)
  end
end

rebuild_bar = function()
  local pins = pin_list()
  if #pins == 0 then
    ui.close("gmbar")
    return
  end
  local items = {}
  for _, pin in ipairs(pins) do
    items[#items + 1] = pin_caption(pin)
  end
  ui.window("gmbar", {
    title = "GM",
    hud = true,
    width = 520,
    help = "Pinned commands and NM spawns. A command with no arguments runs. An NM spawns. A command that needs arguments opens.",
    elements = {
      { type = "buttons", id = "pins", items = items },
    },
  })
  ui.show("gmbar")
end

-- res.zone once per zone, when the dropdown is rebuilt. A keystroke reads
-- the cache. A name the client does not have yet stays the catalogue's.
local function lookup_zone_caption(id)
  local name = res.zone(id)
  if type(name) == "string" and name ~= "" then return name end
  return nm_zone_name[id] or tostring(id)
end

local function zone_caption(id)
  return nm_zone_caption[id] or nm_zone_name[id] or tostring(id)
end

local function rebuild_nm_zones(select_id)
  nm_zone_caption = {}
  local rows = {}
  local have = {}
  for _, id in ipairs(nm_zone_ids) do
    local caption = lookup_zone_caption(id)
    nm_zone_caption[id] = caption
    rows[#rows + 1] = { id = id, caption = caption }
    have[id] = true
  end
  if select_id and not have[select_id] then
    local caption = lookup_zone_caption(select_id)
    nm_zone_caption[select_id] = caption
    rows[#rows + 1] = { id = select_id, caption = caption }
  end
  table.sort(rows, function(a, b)
    if a.caption == b.caption then return a.id < b.id end
    return a.caption < b.caption
  end)
  local seen = {}
  for _, row in ipairs(rows) do
    seen[row.caption] = (seen[row.caption] or 0) + 1
  end
  local items = { "All zones" }
  nm_zone_order = {}
  for _, row in ipairs(rows) do
    local caption = row.caption
    if seen[row.caption] > 1 then
      caption = caption .. " (" .. row.id .. ")"
    end
    items[#items + 1] = caption
    nm_zone_order[#nm_zone_order + 1] = row.id
  end
  local at = 1
  if select_id then
    for i, id in ipairs(nm_zone_order) do
      if id == select_id then
        at = i + 1
        break
      end
    end
  end
  ui.update("gm", "nmzone", { items = items, at = at })
  return at
end

local function selected_nm_zone()
  local got = ui.get("gm", "nmzone")
  local at = (got and got.at) or 1
  if at <= 1 then return nil end
  return nm_zone_order[at - 1]
end

local function level_range(nm)
  if nm.lmin == nm.lmax then return tostring(nm.lmin) end
  return nm.lmin .. "-" .. nm.lmax
end

local function selected_nm()
  local got = ui.get("gm", "nms")
  local at = (got and got.at) or 1
  return shown_nms[at]
end

local function refresh_nms()
  local query = ""
  local got = ui.get("gm", "nmq")
  if got and got.text then query = got.text:lower() end
  local zone_id = selected_nm_zone()
  local matched = {}
  for _, nm in ipairs(nm_catalog) do
    if not zone_id or nm.zone_id == zone_id then
      local id_text = tostring(nm.id)
      -- The row label is the name, or "Name (id)" when several spawns share it.
      local shown = nm.label:lower()
      if query == "" or shown:find(query, 1, true) or id_text:find(query, 1, true) then
        matched[#matched + 1] = nm
      end
    end
  end
  -- All zones: the Zone column is the cached caption, so the rows follow it.
  if not zone_id then
    table.sort(matched, function(a, b)
      local ca = nm_zone_caption[a.zone_id] or nm_zone_name[a.zone_id] or ""
      local cb = nm_zone_caption[b.zone_id] or nm_zone_name[b.zone_id] or ""
      if ca ~= cb then return ca < cb end
      if a.zone_id ~= b.zone_id then return a.zone_id < b.zone_id end
      if a.label ~= b.label then return a.label < b.label end
      return a.id < b.id
    end)
  end
  shown_nms = matched
  local rows = {}
  local columns = {
    { title = "NM" },
    { title = "Level", width = 56, align = "right" },
    { title = "Id", width = 88, align = "right" },
  }
  if not zone_id then
    columns[#columns + 1] = { title = "Zone", width = 120 }
  end
  for _, nm in ipairs(matched) do
    local row = { nm.label, level_range(nm), tostring(nm.id) }
    if not zone_id then
      row[#row + 1] = nm_zone_caption[nm.zone_id] or nm_zone_name[nm.zone_id] or tostring(nm.zone_id)
    end
    rows[#rows + 1] = row
  end
  ui.update("gm", "nms", { rows = rows, columns = columns, at = 1 })
  -- Only this sentence tracks the list. A send, a pin, or the zone-name
  -- notice stays until the player does something else.
  local status = ui.get("gm", "status")
  local text = status and status.text or ""
  if text == "Zone names are not available yet." then
    return
  end
  local empty_zone = zone_id and query == "" and #shown_nms == 0
  if empty_zone and (text == "Ready." or text == "No NMs in this zone.") then
    ui.update("gm", "status", { text = "No NMs in this zone." })
  elseif text == "No NMs in this zone." and #shown_nms > 0 then
    ui.update("gm", "status", { text = "Ready." })
  end
end

local function focus_nm_zone()
  rebuild_nm_zones(game.zone())
  refresh_nms()
end

local function set_nm_pin(nm, want)
  local list = pin_list()
  local at = nil
  for i, pinned in ipairs(list) do
    if type(pinned) == "table" and pinned.id == nm.id then
      at = i
      break
    end
  end
  if want then
    if at then
      notify(nm.label .. " is already pinned.")
      return
    end
    if #list >= MAX_PINS then
      notify("The bar holds " .. MAX_PINS .. " pins. Unpin one first.")
      return
    end
    list[#list + 1] = { kind = "nm", id = nm.id }
    save_pins(list)
    notify("Pinned " .. nm.label)
    return
  end
  if not at then
    notify(nm.label .. " is not pinned.")
    return
  end
  table.remove(list, at)
  save_pins(list)
  notify("Unpinned " .. nm.label)
end

local function on_nm(index)
  local nm = selected_nm()
  if not nm then
    notify("No NM in the list.")
    return
  end
  if index == 1 then
    send_line("!spawnmob " .. nm.id)
  elseif index == 2 then
    local here = game.zone()
    if here and here == nm.zone_id then
      notify("You are already in " .. zone_caption(nm.zone_id) .. ".")
      return
    end
    send_line("!zone " .. nm.zone_id)
  elseif index == 3 then
    send_line("!despawnmob " .. nm.id)
  elseif index == 4 then
    set_nm_pin(nm, true)
  else
    set_nm_pin(nm, false)
  end
end

local function main_spec(job_kind)
  return {
    title = "GM Tools",
    width = 520,
    help = "Nothing is sent until you click. /gm closes this window. The NMs tab spawns a mob by its id.",
    elements = {
      { type = "tabs", id = "tabs", items = { "Travel", "Self", "Spawn", "NMs", "Commands", "History" } },
      { type = "text", id = "status", text = "Ready." },
      { type = "text", id = "target", text = "Target: (none)" },

      { type = "input", id = "who", label = "Player or bot", text = "", max = 20, page = 1,
        tip = "Blank uses your current target. Bring asks before it moves them." },
      { type = "buttons", id = "travel", items = { "Go to", "Bring" }, page = 1 },
      { type = "input", id = "zoneq", label = "Zone search", text = "", max = 64, page = 1,
        tip = "Filters by name or id. Choosing a row warps you with !zone." },
      { type = "list", id = "zones", height = 8, rows = {}, page = 1,
        columns = { { title = "Zone" }, { title = "Id", width = 48, align = "right" } },
        tip = "Enter or a click warps to that zone." },

      { type = "input", id = "level", label = "Level", text = "", max = 2, page = 2,
        tip = "1 to 99. Set my level uses it. Change my job uses it only when it is filled." },
      { type = job_kind, id = "job", label = "Job", items = jobs, at = 1, page = 2 },
      { type = "buttons", id = "jobact", items = { "Set my level", "Change my job" }, page = 2 },
      { type = "buttons", id = "self", items = { "Heal", "Raise", "GM icon", "Hide" }, page = 2,
        tip = "Heal is !hp on you. Raise is !raise 3. GM icon is !togglegm. Hide is !hide." },

      { type = "input", id = "mob", label = "Mob id", text = "", max = 12, page = 3,
        tip = "Spawn needs a mob id typed here. Leave this blank to despawn the mob you have targeted. Despawn asks first." },
      { type = "buttons", id = "mobact", items = { "Spawn", "Despawn" }, page = 3 },
      { type = "input", id = "item", label = "Item name or id", text = "", max = 64, page = 3,
        tip = "One word, or an id. A two-word name will not survive the server's split." },
      { type = "input", id = "qty", label = "Quantity", text = "1", max = 4, page = 3 },
      { type = "buttons", id = "itemact", items = { "Add item" }, page = 3 },
      { type = "input", id = "gil", label = "Gil to add", text = "", max = 8, page = 3,
        tip = "Sends !givegil. There is no !addgil on this server." },
      { type = "buttons", id = "gilact", items = { "Add gil" }, page = 3 },

      { type = job_kind, id = "nmzone", label = "Zone", items = { "All zones" }, at = 1, page = 4,
        tip = "Starts on the zone you are in. All zones lists every NM." },
      { type = "input", id = "nmq", label = "Search", text = "", max = 64, page = 4,
        tip = "Filters by name or mob id." },
      { type = "list", id = "nms", height = 8, rows = {}, page = 4,
        columns = {
          { title = "NM" },
          { title = "Level", width = 56, align = "right" },
          { title = "Id", width = 88, align = "right" },
        },
        tip = "One row per spawn id. The same name with several ids is listed once for each. A level of 0 is the file's default: a script sets it when the NM spawns." },
      { type = "buttons", id = "nmact", items = { "Spawn", "Go there", "Despawn", "Pin", "Unpin" }, page = 4,
        tip = "Spawn sends !spawnmob. Go there warps with !zone when the NM is in another zone. Despawn asks first. Pin adds a spawn button to the bar." },

      { type = "input", id = "find", label = "Search commands", text = "", max = 64, page = 5 },
      { type = "list", id = "cmds", height = 10, rows = {}, page = 5,
        columns = { { title = "Command" }, { title = "GM", width = 40, align = "right" } },
        tip = "Enter opens the command. GM is the level the server requires. Level 4 and above is marked." },
      { type = "text", id = "permtip", dim = true, page = 5,
        text = "The client cannot read your GM level, so commands are not greyed out." },
      { type = "buttons", id = "cmdact", items = { "Pin", "Unpin" }, page = 5,
        tip = "Pins sit on the GM bar. The bar holds 8." },

      { type = "list", id = "hist", height = 10, rows = {}, page = 6,
        columns = { { title = "Recent commands" } } },
      { type = "buttons", id = "histact", items = { "Run again", "Clear" }, page = 6 },
    },
  }
end

local ok, err = pcall(ui.window, "gm", main_spec("dropdown"))
if not ok then
  local msg = tostring(err)
  if msg:find("dropdown", 1, true) or msg:find("unknown element", 1, true) then
    ui.window("gm", main_spec("choice"))
  else
    error(err)
  end
end

ui.on("gm", function(_, e)
  if e.kind == "press" and e.id == "travel" then
    on_travel(e.index)
  elseif e.kind == "press" and e.id == "jobact" then
    on_job(e.index)
  elseif e.kind == "press" and e.id == "self" then
    on_self(e.index)
  elseif e.kind == "press" and e.id == "mobact" then
    on_mob(e.index)
  elseif e.kind == "press" and e.id == "itemact" then
    on_item()
  elseif e.kind == "press" and e.id == "gilact" then
    on_gil()
  elseif e.kind == "press" and e.id == "cmdact" then
    local cmd = selected_cmd()
    if not cmd then
      notify("No command in the list.")
    elseif e.index == 1 then
      if is_pinned(cmd.name) then
        notify("!" .. cmd.name .. " is already pinned.")
      else
        toggle_pin(cmd.name)
      end
    elseif is_pinned(cmd.name) then
      toggle_pin(cmd.name)
    else
      notify("!" .. cmd.name .. " is not pinned.")
    end
  elseif e.kind == "press" and e.id == "histact" then
    if e.index == 1 then
      local at = ui.get("gm", "hist").at or 1
      local line = shown_hist[at]
      if not line then
        notify("No command to run.")
      else
        send_line(line)
      end
    else
      storage.character.history = {}
      storage.save()
      refresh_hist()
      notify("History cleared.")
    end
  elseif e.kind == "select" and e.id == "zones" then
    warp_to(e.index)
  elseif e.kind == "select" and e.id == "cmds" then
    local cmd = shown_cmds[e.index]
    if cmd then open_run(cmd) end
  elseif e.kind == "press" and e.id == "nmact" then
    on_nm(e.index)
  elseif e.kind == "set" and e.id == "nmzone" then
    refresh_nms()
  elseif (e.kind == "edit" or e.kind == "change") and e.id == "zoneq" then
    refresh_zones()
  elseif (e.kind == "edit" or e.kind == "change") and e.id == "find" then
    refresh_cmds()
  elseif (e.kind == "edit" or e.kind == "change") and e.id == "nmq" then
    refresh_nms()
  end
end)

ui.on("gmrun", on_run)
ui.on("gmbar", on_bar)

events.on("target_change", function(id)
  if not ui.is_open("gm") then return end
  refresh_target(id and game.entity(id) or nil)
end)

commands.register("gm", function()
  if ui.is_open("gm") then
    ui.close("gm")
    return
  end
  refresh_target(game.target())
  refresh_zones()
  refresh_cmds()
  refresh_hist()
  focus_nm_zone()
  ui.open("gm")
end)

-- printToPlayer arrives as a chat line. Stash that text. Do not guess, and
-- do not touch the window here: a filter runs outside the mod phase.
filters.chat(function(text, mode, battle)
  if not watch_reply or battle then return end
  if not fill.server_reply(text, mode) then return end
  watch_reply = false
  pending_reply = text
end)

rebuild_bar()
print("GM tools loaded. Type /gm to open the window.")
