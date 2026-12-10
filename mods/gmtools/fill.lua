-- Pure helpers for GM command lines. No client API: tools/test_fill.lua loads this.

local M = {}

-- Commands that only look a character up, or move you to them.
local LOOKUP = {
  ["goto"] = true,
  gotoid = true,
  gotoname = true,
  where = true,
  cansee = true,
  afkcheck = true,
}

-- These apply to the cursor target when the player field is left blank.
-- Taken from scripts/commands that call getCursorTarget and then change that entity.
local CURSOR = {
  hp = true, mp = true, tp = true, up = true, down = true,
  stun = true, immortal = true,
  setmod = true, setskill = true, setallegiance = true, setcraftrank = true,
  setlocalvar = true, setmissionstatus = true,
  setmobflags = true, setmoblevel = true, setmobmod = true,
  quest = true, mission = true, racechange = true, rename = true,
  mobhere = true, mobskill = true, mobsub = true, npchere = true,
  injectaction = true,
  animatenpc = true, animatesubnpc = true, exec = true,
  -- Blank player: a PC cursor's inventory is deleted. Anything else is yours.
  delallinventory = true, delcontaineritems = true,
  -- Blank mob id: the cursor mob is despawned.
  despawnmob = true,
}

-- These ask even with no target and even when the line names you.
local RISKY = {
  exec = "This runs Lua on the server.",
  inject = "This injects a packet.",
  injectaction = "This injects an action packet.",
}

-- posemannequin poses you even when the target field names someone else.
-- garrison is not in CURSOR: a blank player is you, a filled name still asks.
-- exec stays in CURSOR: the Lua string can use the cursor as `target`.
local CURSOR_IGNORES = {
  posemannequin = true,
}

-- A cursor that is not a player is replaced with you.
local CURSOR_PLAYER_ONLY = {
  quest = true,
  mission = true,
  delallinventory = true,
  delcontaineritems = true,
}

local CURSOR_SKIPS_NPC = {
  hp = true, mp = true, tp = true,
  immortal = true, setallegiance = true,
}

-- These scripts treat a missing first argument as "the rest shifts left"
-- (one argument to !setplayerlevel is the level on yourself).
-- Other commands do not: a blank player must stay blank, not become the next word.
local SHIFTS = {
  setplayerlevel = true,
  addeffect = true,
  deleffect = true,
  setplayernation = true,
  animatenpc = true,
  animatesubnpc = true,
  mobsub = true,
  raise = true,
  checkvar = true,
}

local function trim(text)
  return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

function M.is_lookup(name)
  if LOOKUP[name] then return true end
  if name:find("^get") or name:find("^has") or name:find("^check") then
    return true
  end
  return false
end

function M.is_destructive(name)
  -- "kill" as its own word, so "skill" is not a kill command.
  if name:find("despawn", 1, true) then return true end
  if name:find("^del") then return true end
  if name:find("%f[%a]wipe") then return true end
  if name:find("%f[%a]kill") then return true end
  -- breaklinkshell deletes the shell and every pearl. The name has none of the words above.
  if name == "crash" or name == "jail" or name == "breaklinkshell" then return true end
  return false
end

function M.uses_cursor(name)
  return CURSOR[name] == true
end

local function strip_command(usage, name)
  if not usage or not name or name == "" then return usage or "", false end
  local lower = usage:lower()
  local function rest_after(key)
    if lower:sub(1, #key) ~= key then return nil end
    local nxt = lower:sub(#key + 1, #key + 1)
    if nxt ~= "" and not nxt:match("%s") then return nil end
    return (usage:sub(#key + 1):gsub("^%s+", ""))
  end
  local rest = rest_after("!" .. name:lower()) or rest_after(name:lower())
  if rest then return rest, true end
  return usage, false
end

function M.tokens(usage, name)
  local rest, stripped = strip_command(usage, name)
  local out = {}
  local i = 1
  local n = #rest
  while i <= n do
    local c = rest:sub(i, i)
    local close, optional
    if c == "<" then
      close, optional = ">", false
    elseif c == "(" then
      close, optional = ")", true
    elseif c == "{" then
      -- {player} and { name or ID } are optional, same as (player).
      close, optional = "}", true
    elseif c == "[" then
      -- [target] is optional. The server file's extra ")" is not part of it.
      close, optional = "]", true
    end
    if close then
      local j = rest:find(close, i + 1, true)
      if not j then break end
      local label = trim(rest:sub(i + 1, j - 1))
      if label ~= "" then
        out[#out + 1] = { label = label, optional = optional }
      end
      i = j + 1
    elseif stripped and c:match("[%w_]") then
      -- A word outside the brackets is part of the command, like "cs" in !besieged.
      local j = i
      while j <= n and rest:sub(j, j):match("[%w_]") do
        j = j + 1
      end
      out[#out + 1] = { literal = rest:sub(i, j - 1) }
      i = j
    else
      i = i + 1
    end
  end
  return out
end

local function joined(toks, kind)
  local bits = {}
  local all_optional = #toks > 0
  for _, tok in ipairs(toks) do
    bits[#bits + 1] = tok.label
    if not tok.optional then all_optional = false end
  end
  return {
    label = table.concat(bits, ", "),
    optional = all_optional,
    kind = kind,
    blob = true,
  }
end

function M.fields_for(cmd)
  local params = cmd.params or ""
  if params == "" then return {} end
  local toks = M.tokens(cmd.usage or "", cmd.name)
  if params == "b" then
    if #toks <= 1 then
      local label = (toks[1] and toks[1].label) or "arguments"
      local optional = toks[1] and toks[1].optional or false
      return { { label = label, optional = optional, kind = "b" } }
    end
    return { joined(toks, "b") }
  end
  if params == "s" and #toks > 1 then
    return { joined(toks, "s") }
  end
  local fields = {}
  local pi = 1
  local lead = nil
  local function take_lead()
    local got = lead
    lead = nil
    return got
  end
  for _, tok in ipairs(toks) do
    if tok.literal then
      lead = lead and (lead .. " " .. tok.literal) or tok.literal
      if pi <= #params then pi = pi + 1 end
    else
      local kind = params:sub(pi, pi)
      if kind == "" then kind = "s" end
      fields[#fields + 1] = {
        label = tok.label,
        optional = tok.optional,
        kind = kind,
        lead = take_lead(),
      }
      if pi <= #params then pi = pi + 1 end
    end
  end
  while pi <= #params do
    local kind = params:sub(pi, pi)
    local word = ({ s = "text", i = "number", d = "number", b = "arguments" })[kind] or "arg"
    fields[#fields + 1] = {
      label = word .. " " .. pi,
      optional = true,
      kind = kind,
      lead = take_lead(),
    }
    pi = pi + 1
  end
  return fields
end

function M.wants_id(label)
  local l = label:lower()
  if l:find("item", 1, true) then return false end
  if not l:find("id", 1, true) then return false end
  return l:find("mob", 1, true) or l:find("npc", 1, true)
    or l:find("target", 1, true) or l:find("entity", 1, true)
end

local function qualified_name(label)
  -- "name" on its own is a character. "linkshell name" and "skill name" are not.
  local l = label:lower()
  if l:find("linkshell", 1, true) or l:find("variable", 1, true)
      or l:find("file", 1, true) or l:find("skill", 1, true)
      or l:find("spell", 1, true) or l:find("item", 1, true) then
    return false
  end
  return l:find("%f[%a]name%f[%A]") ~= nil
end

local function kind_count(label)
  local l = label:lower()
  local n = 0
  if l:find("player", 1, true) then n = n + 1 end
  if l:find("target", 1, true) then n = n + 1 end
  if l:find("mob", 1, true) then n = n + 1 end
  if l:find("npc", 1, true) then n = n + 1 end
  return n
end

function M.wants_subject(label)
  local l = label:lower()
  if l:find("item", 1, true) then return false end
  -- {'player', 'mob', or 'npc'} is the entity type, not the entity.
  -- mobId|npcId names an id, so a blank field still takes the target.
  if kind_count(label) >= 2 and not l:find("%f[%a]name%f[%A]") and not M.wants_id(label) then
    return false
  end
  if l:find("player", 1, true) or l:find("target", 1, true) then return true end
  if l:find("mob", 1, true) or l:find("npc", 1, true) then return true end
  return qualified_name(label)
end

-- A field whose value can be another player's name. Mob fields are not included.
function M.names_other_player(label)
  local l = label:lower()
  if l:find("mob", 1, true) then return false end
  if l:find("player", 1, true) or l:find("target", 1, true) then return true end
  return qualified_name(label)
end

function M.kind_matches(label, kind)
  if kind == nil then return true end
  local l = label:lower()
  local wants = {}
  if l:find("mob", 1, true) then wants.mob = true end
  if l:find("npc", 1, true) then wants.npc = true end
  if l:find("player", 1, true) then wants.player = true end
  if not wants.mob and not wants.npc and not wants.player then
    return true
  end
  return wants[kind] == true
end

local function use_id(field, target)
  if M.wants_id(field.label) then return true end
  local l = field.label:lower()
  -- "name or ID": a mob or npc is GetMobByID / GetNPCByID. A player is a name.
  if l:find("%f[%a]name%f[%A]") and l:find("id", 1, true) then
    return target and (target.kind == "mob" or target.kind == "npc")
  end
  -- !mobskill's {mob} is an integer slot with no "id" in the label.
  if field.kind ~= "i" and field.kind ~= "d" then return false end
  return l:find("mob", 1, true) or l:find("npc", 1, true) or l:find("target", 1, true)
end

local function from_target(field, target)
  if not target then
    return nil, "No target for " .. field.label .. "."
  end
  if not M.kind_matches(field.label, target.kind) then
    return nil, "That target does not fit " .. field.label .. "."
  end
  if use_id(field, target) then
    if type(target.id) ~= "number" then
      return nil, "Target has no id."
    end
    return tostring(target.id)
  end
  if type(target.name) ~= "string" or target.name == "" then
    return nil, "Target has no name."
  end
  return target.name
end

function M.resolve(fields, values, target, me)
  local out = {}
  for i, field in ipairs(fields) do
    local value = trim(values[i] or "")
    if value:find("[\r\n]") then
      return nil, "Parameters must be one line."
    end
    local mark = value:lower()
    if mark == "<t>" then
      if field.blob then
        return nil, "Type " .. field.label .. " yourself."
      end
      if (field.kind == "i" or field.kind == "d") and not use_id(field, target) then
        return nil, field.label .. " needs a number."
      end
      local filled, err = from_target(field, target)
      if not filled then return nil, err end
      value = filled
    elseif mark == "<me>" then
      if field.kind == "i" or field.kind == "d" then
        return nil, field.label .. " needs a number."
      end
      if type(me) ~= "string" or me == "" then
        return nil, "No character name for <me>."
      end
      value = me
    elseif value == "" and not field.optional and not field.blob and M.wants_subject(field.label) then
      local filled, err = from_target(field, target)
      if not filled then return nil, err end
      value = filled
    end
    out[i] = value
  end
  return out
end

function M.clean_name(text)
  if type(text) ~= "string" then return nil, "missing" end
  text = trim(text)
  if text == "" then return nil, "missing" end
  if text:find("%s") then return nil, "space" end
  if not text:match("^[%w_]+$") then return nil, "chars" end
  return text
end

-- why is the second return from clean_name. who is "target", "you", or nil (a typed name).
function M.name_error(why, who)
  if who == "target" then
    if why == "missing" then
      return "That target has no name."
    elseif why == "space" then
      return "That target's name has a space. A command takes one word."
    end
    return "That target's name has a character other than a letter, digit or underscore."
  elseif who == "you" then
    if why == "missing" then
      return "Your character has no name."
    elseif why == "space" then
      return "Your character's name has a space. A command takes one word."
    end
    return "Your character's name has a character other than a letter, digit or underscore."
  end
  if why == "space" then
    return "Use a single name, without spaces."
  end
  return "Use letters, digits and underscores only."
end

function M.clean_item(text)
  if type(text) ~= "string" then return nil end
  text = trim(text)
  if text == "" then return nil end
  if text:find("%s") then return nil, "space" end
  if not text:match("^[%w_'%+%-%.]+$") then return nil, "chars" end
  return text
end

function M.clean_int(text, lo, hi)
  if type(text) ~= "string" then return nil end
  text = trim(text)
  if not text:match("^%d+$") then return nil end
  local n = tonumber(text)
  if not n or n < lo or n > hi then return nil end
  return n
end

function M.build_line(name, fields, values)
  if not name:match("^[%w_]+$") then
    return nil, "Bad command name."
  end
  local last = #values
  while last > 0 and (values[last] == nil or values[last] == "") do
    last = last - 1
  end
  local first = 1
  if SHIFTS[name] then
    while first <= last and fields[first] and (values[first] == nil or values[first] == "") and fields[first].optional do
      first = first + 1
    end
  end
  for i = first, last do
    if not fields[i] then
      return nil, "Too many parameters."
    end
    if values[i] == nil or values[i] == "" then
      return nil, "Fill in " .. fields[i].label .. " before the later fields."
    end
  end
  local parts = { "!" .. name }
  for i = first, last do
    if fields[i].lead and fields[i].lead ~= "" then
      parts[#parts + 1] = fields[i].lead
    end
    parts[#parts + 1] = values[i]
  end
  return table.concat(parts, " ")
end

function M.split_values(cmd, rest)
  local fields = M.fields_for(cmd)
  rest = rest or ""
  if #fields == 0 then return {} end
  if #fields == 1 and not fields[1].lead and (fields[1].kind == "b" or fields[1].kind == "s") then
    return { rest }
  end
  local words = {}
  for tok in rest:gmatch("%S+") do
    words[#words + 1] = tok
  end
  local values = {}
  local start = 1
  if SHIFTS[cmd.name] and #words < #fields then
    local req = nil
    for i, field in ipairs(fields) do
      if not field.optional then
        req = i
        break
      end
    end
    if req then
      while start < req and (start + #words - 1) < req do
        start = start + 1
      end
    elseif #words > 0 then
      start = #fields - #words + 1
    end
  end
  local at = 1
  for i, field in ipairs(fields) do
    if field.lead then
      for lead in field.lead:gmatch("%S+") do
        if words[at] == lead then at = at + 1 end
      end
    end
    if i < start then
      values[i] = ""
    else
      values[i] = words[at] or ""
      if words[at] then at = at + 1 end
    end
  end
  return values
end

function M.changes_other(name, fields, values, me)
  if M.is_lookup(name) or CURSOR_IGNORES[name] then return false end
  local mine = (me or ""):lower()
  -- !send moves the first name. The second word is where they go.
  if name == "send" then
    local first = nil
    for _, value in ipairs(values or {}) do
      first = (value or ""):match("%S+")
      if first then break end
    end
    if not first or first:match("^%-?%d+$") or first:lower() == mine then
      return false
    end
    return true, first
  end
  for i, field in ipairs(fields) do
    if M.names_other_player(field.label or "") then
      for word in (values[i] or ""):gmatch("%S+") do
        if word:lower() ~= mine and not word:match("^%-?%d+$") then
          return true, word
        end
      end
    end
  end
  return false
end

-- std::from_chars into a 32-bit int. Failure and overflow leave the handler's
-- value at 0, and setHP(0) kills. A leading number is kept ("12abc" is 12).
local function from_chars_int(text)
  local sign, digits = text:match("^(%-?)(%d+)")
  if not digits then return nil end
  local n = tonumber(sign .. digits)
  if not n or n > 2147483647 or n < -2147483648 then return nil end
  return n
end

-- !hp's amount is the only command argument that reaches setHP.
-- 0 kills. So does anything the server's integer parse turns into 0.
-- A negative amount is rejected and does not kill. !mp 0 and !tp 0 do not.
local function hp_zero_kills(fields, values)
  for i, field in ipairs(fields) do
    if field.kind == "i" then
      local value = trim(values[i] or "")
      if value == "" then return false end
      local n = from_chars_int(value)
      return n == nil or n == 0
    end
  end
  return false
end

-- A filled mob id, player, or target is who the script uses. A level, a
-- packet id, or a Lua string is not, so those stay on the cursor.
local function replaces_cursor(field)
  if not field or field.blob then return false end
  local label = field.label or ""
  return M.wants_subject(label) or M.wants_id(label)
end

local function subject_filled(fields, values)
  for i, field in ipairs(fields) do
    if replaces_cursor(field) and trim(values[i] or "") ~= "" then
      return true
    end
  end
  return false
end

function M.reads_cursor(name, fields, values)
  if not M.uses_cursor(name) then return false end
  return not subject_filled(fields or {}, values or {})
end

local function cursor_hit(name, fields, values, me, target)
  if not M.uses_cursor(name) or not target or target.me then
    return nil
  end
  if me and target.name and target.name:lower() == me:lower() then
    return nil
  end
  if CURSOR_SKIPS_NPC[name] and target.kind == "npc" then
    return nil
  end
  if CURSOR_PLAYER_ONLY[name] and target.kind ~= "player" then
    return nil
  end
  -- !despawnmob only accepts a mob. A player cursor is an error, not the victim.
  if name == "despawnmob" and target.kind ~= "mob" then
    return nil
  end
  if subject_filled(fields, values) then
    return nil
  end
  if target.name and target.name ~= "" then return target.name end
  return "target"
end

function M.confirm_reason(name, fields, values, me, target)
  fields = fields or {}
  values = values or {}
  if name == "crash" then
    return "This crashes the server."
  end
  if RISKY[name] then
    local msg = RISKY[name]
    local who = cursor_hit(name, fields, values, me, target)
    if who then
      return msg .. " It uses your current target (" .. who .. ")."
    end
    return msg
  end
  local who = cursor_hit(name, fields, values, me, target)
  if name == "hp" and hp_zero_kills(fields, values) then
    local other, person = M.changes_other(name, fields, values, me)
    local victim = who or (other and person or nil)
    if victim then
      return "This sets HP to 0, which kills " .. victim .. "."
    end
    return "This sets HP to 0, which kills you."
  end
  if M.is_destructive(name) then
    if who then
      return "This can kill, despawn, delete, wipe or jail. It uses your current target (" .. who .. ")."
    end
    return "This can kill, despawn, delete, wipe or jail."
  end
  local other, person = M.changes_other(name, fields, values, me)
  if other then
    return "This changes another player (" .. person .. ")."
  end
  if who then
    return "This can change your current target (" .. who .. ")."
  end
  return nil
end

-- chat.md: the client prints a system message, including printToPlayer's
-- default channel, in mode 200. Say, shout and the other player modes are
-- 9 through 15. A player's line is not this reply.
local SYSTEM_MODE = 200

-- The server's own reply to !spawnmob / !despawnmob, the whole line.
-- The client shows that text and does not decide whether the mob is up.
function M.server_reply(text, mode)
  if mode ~= SYSTEM_MODE then return false end
  if type(text) ~= "string" or text == "" then return false end
  if text:match("^Spawned .+ %d+%.?$") then return true end
  -- In an instance the script adds " in <instance>." after the mob id.
  if text:match("^Spawned .+ %d+ in .+%.$") then return true end
  if text:match("^Despawned .+ %d+%.$") then return true end
  if text:match("^Mob is already spawned$") then return true end
  if text:match("^Invalid mob ?ID%.?$") then return true end
  -- The same scripts' other lines, the whole line. A player's sentence
  -- that merely contains the words does not match.
  if text:match("^You must provide a mob ID%.$") then return true end
  if text:match("^You must either provide a mobID or target a mob%.$") then return true end
  if text:match("^Invalid despawn time%.$") then return true end
  if text:match("^Invalid respawn time%.$") then return true end
  return false
end

-- Several spawn ids share a name. The row (and a pin) names which one.
function M.nm_label(name, id, shared)
  if shared then return name .. " (" .. id .. ")" end
  return name
end

return M
