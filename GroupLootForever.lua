-- Group Loot Forever: counts who picked Need, Greed, Disenchant, Transmog or Pass on each
-- group loot roll, and who has not picked yet. Names show on hover, in class colours,
-- each with its level.
--
-- Where it shows: on the game's own roll frame while it is open, a number in the corner
-- of each button (its tooltip gets the names) and the pending count, in gold, left of the
-- Need and Greed buttons. The game closes that frame once you pick; nothing shows after
-- that. Up to 0.2.0 a panel of this addon's own kept the roll after the pick; Rafael had
-- it removed on 2026-11-24.
-- "Pending N" beside the frame, outside its right edge, showed on the /glf test copy but
-- not on a real roll (2026-11-23, cause not found), so the count now sits inside the frame.
-- The roll frame on this client, seen with /glf dump on 2026-11-22: GroupLootFrame1..4,
-- 277x67, each with .rollID, .Background, .Border, .IconFrame (.Icon, .Border), .Name,
-- .Timer (StatusBar) and .LootButtonContainer holding NeedButton, GreedButton,
-- PassButton and TransmogButton (atlas lootroll-toast-icon-<need|greed|pass|transmog>-up).
-- Older layouts (frame.NeedButton, GroupLootFrame1NeedButton) are tried too.
-- There is no GroupLootFrameTemplate, so /glf test clones GroupLootFrame1 part by part.
-- GroupLootContainer is hidden with no anchor until a roll shows: a frame anchored to it
-- is not drawn, so the copy uses the spot saved from a real roll frame.
--
-- Where the picks come from:
-- 1. The loot chat lines. Forever's GlobalStrings (build 1.60.1.70959, wago.tools) have
--    "|HlootHistory:%d|h[Loot]|h: %s has selected Need for: %s" and the like; the
--    patterns below are built from those globals, so another locale works too. Who can
--    roll is then the group, online, when the roll starts. Someone out of range gets no
--    roll and stays pending.
-- 2. C_LootHistory, the modern client's loot history (the "Waiting on:" list of the loot
--    rolls window). When it returns players for the drop, that list replaces the group.
-- Not confirmed in game (2026-11-22): what C_LootHistory returns on Forever. GaarLootForever
-- says CANCEL_LOOT_ROLL comes when you pick, so a roll ends only on the "won" or "Everyone
-- passed" line, when the history names a winner, at CANCEL_ALL_LOOT_ROLLS, or when the
-- roll time runs out. /glf debug logs all of it.
--
-- Nothing here is secure code: the counts update in combat. Names and chat
-- text can be secret values on the modern client; those are skipped.
--
-- Text sits only on button font strings (SetText): on Forever a separate font string
-- stayed blank in Rogue Poison (2026-11-19), for a reason never found.
--
-- WoW 3.3.5a (Wrath, private servers such as TrinityCore), the same file:
-- * The chat lines are built by the client from its own GlobalStrings
--   (FrameXML/GlobalStrings.lua, in the client's locale). TrinityCore's SMSG_LOOT_ROLL /
--   SMSG_LOOT_ROLL_WON / SMSG_LOOT_ALL_PASSED carry only GUIDs, the item id, a roll number
--   and a roll type (Group::SendLootRoll), never text, so the patterns built from the
--   globals fit any server and any locale. Differences from Forever: the lines have no
--   "|HlootHistory:%d|h[Loot]|h: " prefix, the NO_SPAM lines use positional arguments
--   ("%1$s won: %3$s (Need - %2$d)"), and there is no Transmog and no OFF_SPEC line.
-- * The server tells every player in the roll about the automatic passes before it
--   starts the roll, so those lines arrive before START_LOOT_ROLL: kept in `early`.
-- * The roll frame is GroupLootFrame1..4 from FrameXML/LootFrame.xml: frame.needButton
--   (GroupLootFrame1RollButton), greedButton, disenchantButton and passButton (the X).
-- * No IsInRaid, GetNumGroupMembers, C_Timer, C_LootHistory or Ambiguate, and
--   RAID_CLASS_COLORS has r, g, b only; each has a fallback below.
-- Not run in a 3.3.5 client yet: tests/test_rolls.py covers it with a stub of that API.

local addon = {}
GroupLootForever = addon

local LOG_MAX = 1000
local TIMEOUT_EXTRA = 5 -- seconds past the roll time before a row is dropped anyway
local EARLY_TIME = 5 -- seconds a pick that came before its roll starts is kept
local TEST_TIME = 30

local CATS = {
  { key = "pending", label = "Pending", color = "ffd100" },
  { key = "need", label = NEED or "Need", color = "40ff40" },
  { key = "greed", label = GREED or "Greed", color = "40c0ff" },
  { key = "de", label = ROLL_DISENCHANT or "Disenchant", color = "c080ff", optional = true },
  { key = "transmog", label = "Transmog", color = "ff80ff", optional = true },
  { key = "pass", label = PASS or "Pass", color = "b0b0b0" },
}
addon.CATS = CATS
local LABEL = {}
for _, cat in ipairs(CATS) do LABEL[cat.key] = cat end

-- The game's roll frame buttons, by category: the names to try, as a key of the frame's
-- LootButtonContainer (Mainline, Forever), a key of the frame, or the end of the frame's
-- global name (3.3.5: GroupLootFrame1RollButton is Need).
local BUTTONS = {
  need = { "NeedButton", "needButton", "RollButton" },
  greed = { "GreedButton", "greedButton" },
  de = { "DisenchantButton", "disenchantButton" },
  transmog = { "TransmogButton" },
  pass = { "PassButton", "passButton" },
}

local function secret(v) return issecretvalue ~= nil and issecretvalue(v) end

-- Older clients ----------------------------------------------------------------------

local function inGroup()
  if IsInGroup then return IsInGroup() end
  return GetNumRaidMembers() > 0 or GetNumPartyMembers() > 0
end

-- The unit ids of the group: raid1..n, or player and party1..n.
local function groupUnits()
  local list = {}
  if IsInRaid then
    if IsInRaid() then
      for i = 1, GetNumGroupMembers() do list[#list + 1] = "raid" .. i end
    else
      list[1] = "player"
      for i = 1, GetNumSubgroupMembers() do list[#list + 1] = "party" .. i end
    end
  elseif GetNumRaidMembers() > 0 then
    -- 3.3.5: the raid count includes you.
    for i = 1, GetNumRaidMembers() do list[#list + 1] = "raid" .. i end
  else
    list[1] = "player"
    for i = 1, GetNumPartyMembers() do list[#list + 1] = "party" .. i end
  end
  return list
end

-- C_Timer.After, or on 3.3.5 an OnUpdate frame that is hidden while nothing waits.
local after = C_Timer and C_Timer.After
if not after then
  local queue = {}
  local driver = CreateFrame("Frame")
  driver:Hide()
  driver:SetScript("OnUpdate", function(self, elapsed)
    for i = #queue, 1, -1 do
      local q = queue[i]
      q.t = q.t - elapsed
      if q.t <= 0 then
        tremove(queue, i)
        q.fn()
      end
    end
    if #queue == 0 then self:Hide() end
  end)
  after = function(sec, fn)
    tinsert(queue, { t = sec, fn = fn })
    driver:Show()
  end
end

-- "ffrrggbb" of a class: RAID_CLASS_COLORS.<class>.colorStr, or built from r, g, b (3.3.5).
local function classColor(class)
  local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
  if type(c) ~= "table" then return nil end
  if c.colorStr then return c.colorStr end
  if c.r and c.g and c.b then
    return format("ff%02x%02x%02x", math.floor(c.r * 255 + 0.5), math.floor(c.g * 255 + 0.5),
      math.floor(c.b * 255 + 0.5))
  end
end

local function log(fmt, ...)
  if not (GroupLootForeverDB and GroupLootForeverDB.debug) then return end
  local args = { ... }
  for i = 1, select("#", ...) do
    local v = args[i]
    args[i] = secret(v) and "<secret>" or tostring(v):gsub("|", "||")
  end
  local line = format("%s %.2f " .. fmt, date("%H:%M:%S"), GetTime(), unpack(args, 1, select("#", ...)))
  local l = GroupLootForeverDB.log
  tinsert(l, line)
  while #l > LOG_MAX do tremove(l, 1) end
end

-- Chat lines. "done" ends the roll. Order matters: "Everyone passed on: %s" would also
-- match "%s passed on: %s", and "You passed on: %s" would match it with the name "You",
-- so the end lines go first, then your own lines, then everyone else's. On 3.3.5 the lines
-- have no prefix, so "%s automatically passed on: %s because he cannot..." would also match
-- "%s passed on: %s" (with the name "Thrall automatically"): the automatic passes go
-- before the plain one.
local LINES = {
  { "LOOT_ROLL_ALL_PASSED", "done", true },
  { "LOOT_ROLL_YOU_WON", "done", true },
  { "LOOT_ROLL_WON", "done" },
  { "LOOT_ROLL_YOU_WON_NO_SPAM_NEED", "done", true },
  { "LOOT_ROLL_YOU_WON_NO_SPAM_NEED_OFF_SPEC", "done", true },
  { "LOOT_ROLL_YOU_WON_NO_SPAM_GREED", "done", true },
  { "LOOT_ROLL_YOU_WON_NO_SPAM_DE", "done", true },
  { "LOOT_ROLL_YOU_WON_NO_SPAM_TRANSMOG", "done", true },
  { "LOOT_ROLL_WON_NO_SPAM_NEED", "done" },
  { "LOOT_ROLL_WON_NO_SPAM_NEED_OFF_SPEC", "done" },
  { "LOOT_ROLL_WON_NO_SPAM_GREED", "done" },
  { "LOOT_ROLL_WON_NO_SPAM_DE", "done" },
  { "LOOT_ROLL_WON_NO_SPAM_TRANSMOGRIFICATION", "done" },
  { "LOOT_ROLL_NEED_SELF", "need", true },
  { "LOOT_ROLL_NEED_SELF_OFF_SPEC", "need", true },
  { "LOOT_ROLL_GREED_SELF", "greed", true },
  { "LOOT_ROLL_DISENCHANT_SELF", "de", true },
  { "LOOT_ROLL_PASSED_SELF", "pass", true },
  { "LOOT_ROLL_PASSED_SELF_AUTO", "pass", true },
  { "LOOT_ROLL_NEED", "need" },
  { "LOOT_ROLL_GREED", "greed" },
  { "LOOT_ROLL_DISENCHANT", "de" },
  { "LOOT_ROLL_PASSED_AUTO", "pass" },
  { "LOOT_ROLL_PASSED_AUTO_FEMALE", "pass" },
  { "LOOT_ROLL_PASSED", "pass" },
}

-- "%s" and "%d" become captures; the player is the first "%s" (unless the line is your
-- own) and the item link is the last one. A positional "%2$s" (3.3.5's "%1$s won: %3$s
-- (Need - %2$d)", and other locales reorder them) is the argument it names, so the
-- player is the "%s" with the lowest argument number and the link the one with the
-- highest; the captures stay in the order they appear in the line.
local patterns
local function compile()
  patterns = {}
  for _, l in ipairs(LINES) do
    local fmt = _G[l[1]]
    if type(fmt) == "string" then
      local order, seq = {}, 0
      local p = fmt:gsub("%%(%d*)%$?([sd])", function(n, t)
        seq = seq + 1
        order[#order + 1] = { t = t, arg = tonumber(n) or seq }
        return "\1"
      end)
      p = p:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"):gsub("\1", "(.-)")
      local nameAt, linkAt
      for i, o in ipairs(order) do
        if o.t == "s" then
          if not nameAt or o.arg < order[nameAt].arg then nameAt = i end
          if not linkAt or o.arg > order[linkAt].arg then linkAt = i end
        end
      end
      tinsert(patterns, { pat = "^" .. p .. "$", cat = l[2], mine = l[3], nameAt = nameAt, linkAt = linkAt })
    end
  end
end

local function itemKey(link) return type(link) == "string" and link:match("item:(%d+)") or nil end

local function short(name)
  if type(name) ~= "string" or secret(name) then return nil end
  return Ambiguate and Ambiguate(name, "short") or name:match("^[^-]+")
end

-- Group member name -> unit.
local function units()
  local map = {}
  for _, unit in ipairs(groupUnits()) do
    local name = UnitName(unit)
    if name and not secret(name) then map[name] = unit end
  end
  return map
end

local rolls = {} -- active rolls, oldest first
addon.rolls = rolls
local refresh

-- Picks whose roll has not started yet (see the 3.3.5 note at the top): { key, who, cat, at }.
local early = {}
local function keepEarly(key, who, cat)
  local now = GetTime()
  for i = #early, 1, -1 do
    if now - early[i].at > EARLY_TIME then tremove(early, i) end
  end
  if key and who then tinsert(early, { key = key, who = who, cat = cat, at = now }) end
end

local function finish(r, why)
  for i, x in ipairs(rolls) do
    if x == r then
      tremove(rolls, i)
      log("finish roll %s (%s)", r.id, why)
      refresh()
      return
    end
  end
end

-- Names in one category of a roll, sorted.
function addon.names(r, key)
  local list = {}
  for name in pairs(r.who) do
    if (r.choice[name] or "pending") == key then list[#list + 1] = name end
  end
  table.sort(list)
  return list
end

-- "Name (32)" with the name in its class colour.
function addon.describe(name, class, level)
  local color = classColor(class)
  local text = color and ("|c" .. color .. name .. "|r") or name
  return format("%s (%s)", text, (level and level > 0) and level or "??")
end

local function startRoll(id, rollTime)
  for _, r in ipairs(rolls) do
    if r.id == id then return r end
  end
  local link = GetLootRollItemLink(id)
  local texture, name, _, quality = GetLootRollItemInfo(id)
  local r = { id = id, link = link, key = itemKey(link), texture = texture, name = name,
    quality = quality, who = {}, choice = {}, class = {}, level = {} }
  for n, unit in pairs(units()) do
    if UnitIsConnected(unit) then
      r.who[n] = true
      r.class[n] = select(2, UnitClass(unit))
    end
  end
  tinsert(rolls, r)
  log("start roll %s %s time %s", id, link, rollTime)
  keepEarly() -- drops the old ones
  for i = #early, 1, -1 do
    local e = early[i]
    if e.key == r.key then
      tremove(early, i)
      if not r.choice[e.who] then
        r.who[e.who], r.choice[e.who] = true, e.cat
        log("early %s %s", e.cat, e.who)
      end
    end
  end
  if type(rollTime) == "number" and rollTime > 0 then
    after(rollTime / 1000 + TIMEOUT_EXTRA, function() finish(r, "timeout") end)
  end
  refresh()
  return r
end
addon.startRoll = startRoll

local function onChat(msg)
  if type(msg) ~= "string" or secret(msg) then return end
  if not patterns then compile() end
  for _, p in ipairs(patterns) do
    local caps = { msg:match(p.pat) }
    if caps[1] then
      local key = itemKey(caps[p.linkAt])
      local who = p.mine and UnitName("player") or short(caps[p.nameAt])
      log("chat %s %s item %s", p.cat, who, key)
      local open = false
      for _, r in ipairs(rolls) do
        if r.key == key then
          open = true
          if p.cat == "done" then finish(r, "chat"); return end
          -- Two rolls for the same item: the pick goes to the oldest one still open for
          -- this player.
          if who and not r.choice[who] then
            r.who[who], r.choice[who] = true, p.cat
            refresh()
            return
          end
        end
      end
      -- No roll for that item yet: the server sends the automatic passes before it starts it.
      if not open and p.cat ~= "done" then keepEarly(key, who, p.cat) end
      return
    end
  end
end
addon.onChat = onChat

-- Enum.EncounterLootDropRollState on the modern client: NeedMainSpec 0, NeedOffSpec 1,
-- Transmog 2, Greed 3, NoRoll 4 (not picked yet), Pass 5.
local STATES
local function states()
  local E = Enum and Enum.EncounterLootDropRollState or {}
  return { [E.NeedMainSpec or 0] = "need", [E.NeedOffSpec or 1] = "need",
    [E.Transmog or 2] = "transmog", [E.Greed or 3] = "greed", [E.Pass or 5] = "pass" }
end

local function onHistory(encounterID, lootListID)
  local H = C_LootHistory
  if not (H and H.GetSortedInfoForDrop) then return end
  local drop = H.GetSortedInfoForDrop(encounterID, lootListID)
  if type(drop) ~= "table" then log("history %s %s: no drop", encounterID, lootListID) return end
  local tag = tostring(encounterID) .. ":" .. tostring(lootListID)
  local infos = type(drop.rollInfos) == "table" and drop.rollInfos or {}
  log("history %s %s winner %s allPassed %s players %d", tag, drop.itemHyperlink,
    drop.winner and drop.winner.playerName, drop.allPassed, #infos)
  for _, info in ipairs(infos) do
    log("  %s %s state %s roll %s", info.playerName, info.playerClass, info.state, info.roll)
  end
  local r
  for _, x in ipairs(rolls) do
    if x.drop == tag then r = x break end
  end
  if not r then
    local key = itemKey(drop.itemHyperlink)
    for _, x in ipairs(rolls) do
      if not x.drop and x.key == key then r = x break end
    end
  end
  if not r then return end
  r.drop = tag
  if #infos > 0 then
    STATES = STATES or states()
    local who, choice = {}, {}
    for _, info in ipairs(infos) do
      local name = short(info.playerName)
      if name then
        who[name] = true
        if type(info.playerClass) == "string" then r.class[name] = info.playerClass end
        -- The chat line can arrive before the history catches up: keep that pick.
        choice[name] = STATES[info.state] or r.choice[name]
      end
    end
    r.who, r.choice = who, choice
  end
  if drop.winner or drop.allPassed then finish(r, "history") else refresh() end
end
addon.onHistory = onHistory

-- Tooltips --------------------------------------------------------------------------

-- Where the game opens its roll frames. GroupLootContainer has no anchor until a roll
-- shows (Forever 2026-11-22: "Button 256x1 hidden", no points), and a frame anchored to
-- it is not drawn. So: the container once it has an anchor, else where a real roll frame
-- was last seen (saved), else the bottom centre of the screen, a guess.
local function atRollFrames(f)
  f:ClearAllPoints()
  local c, at = GroupLootContainer, GroupLootForeverDB.rollAt
  if type(c) == "table" and c:GetNumPoints() > 0 then
    f:SetPoint("BOTTOM", c, "BOTTOM")
  elseif at then
    f:SetPoint("BOTTOM", UIParent, "BOTTOMLEFT", at[1], at[2])
  else
    f:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 200)
  end
end

-- A real roll frame on screen: remember its bottom centre, in UIParent units.
local function seeRollFrame(frame)
  local x, y = frame:GetCenter(), frame:GetBottom()
  if not x or not y then return end
  local s = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
  GroupLootForeverDB.rollAt = { x * s, y * s }
end

local function hideTooltip() GameTooltip:Hide() end

-- The names of one category on the tooltip. With a title, the tooltip is ours: it is
-- cleared and titled. Without, the lines go under what the game already put there.
local function nameLines(owner, r, key, title)
  local names = r and addon.names(r, key) or {}
  if #names == 0 then return end
  if title then
    GameTooltip:SetOwner(owner, "ANCHOR_TOP")
    GameTooltip:AddLine(title)
  end
  local map = units()
  for _, name in ipairs(names) do
    local unit = map[name]
    local level = unit and UnitLevel(unit) or r.level[name]
    local class = r.class[name] or (unit and select(2, UnitClass(unit)))
    GameTooltip:AddLine(addon.describe(name, class, level))
  end
  GameTooltip:Show()
end

local function showNames(self)
  nameLines(self, self.roll, self.cat.key, self.cat.label)
end

-- The game's roll frame ---------------------------------------------------------------

local function rollFrames()
  local list, seen = {}, {}
  local function add(f)
    if type(f) == "table" and not seen[f] then seen[f] = true; list[#list + 1] = f end
  end
  for i = 1, 4 do add(_G["GroupLootFrame" .. i]) end
  add(GroupLootForeverTestFrame)
  local c = GroupLootContainer
  if type(c) == "table" and type(c.rollFrames) == "table" then
    for _, f in pairs(c.rollFrames) do add(f) end
  end
  return list
end

-- One button of a roll frame, by category (BUTTONS).
local function findButton(frame, cat)
  local box = frame.LootButtonContainer
  local name = frame.GetName and frame:GetName()
  for _, key in ipairs(BUTTONS[cat]) do
    if type(box) == "table" and type(box[key]) == "table" then return box[key] end
    if type(frame[key]) == "table" then return frame[key] end
    if name and type(_G[name .. key]) == "table" then return _G[name .. key] end
  end
end

local function frameRoll(frame)
  local id = frame.rollID
  if id == nil or secret(id) or not frame:IsShown() then return nil end
  for _, r in ipairs(rolls) do
    if r.id == id then return r end
  end
end

-- What this addon adds to one roll frame, made once per frame (the game reuses them).
local decorated = {}
local function decorate(frame)
  local d = decorated[frame]
  if d then return d end
  d = { badges = {} }
  for key in pairs(BUTTONS) do
    local b = findButton(frame, key)
    if b then
      -- The number, on a frame of ours with the mouse off, so clicks reach the button.
      local badge = CreateFrame("Button", nil, b)
      badge.glfOwn = true
      badge:EnableMouse(false)
      badge:SetSize(16, 12)
      badge:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 3, -2)
      badge:SetFrameLevel(b:GetFrameLevel() + 2)
      badge:SetNormalFontObject(NumberFontNormal or "NumberFontNormal")
      badge:Hide()
      d.badges[key] = badge
      -- Runs after the game's own OnEnter, so the names go under its tooltip.
      b:HookScript("OnEnter", function(self)
        local r = frameRoll(frame)
        nameLines(self, r, key, not GameTooltip:IsOwned(self) and LABEL[key].label or nil)
      end)
    end
  end
  -- The pending count, left of the Need button's bottom corner: between Need and Greed.
  local need = findButton(frame, "need")
  if need then
    d.pending = CreateFrame("Button", nil, frame)
    d.pending.glfOwn = true
    d.pending:SetSize(20, 14)
    d.pending:SetPoint("RIGHT", need, "BOTTOMLEFT", -2, 0)
    d.pending:SetFrameLevel(need:GetFrameLevel() + 2)
    d.pending:SetNormalFontObject(NumberFontNormal or "NumberFontNormal")
    d.pending.cat = LABEL.pending
    d.pending:SetScript("OnEnter", showNames)
    d.pending:SetScript("OnLeave", hideTooltip)
    d.pending:Hide()
  end
  frame:HookScript("OnShow", function() refresh() end)
  frame:HookScript("OnHide", function() refresh() end)
  decorated[frame] = d
  return d
end

function refresh()
  for _, frame in ipairs(rollFrames()) do
    local d = decorate(frame)
    local r = frameRoll(frame)
    if r and frame ~= GroupLootForeverTestFrame then seeRollFrame(frame) end
    for key, badge in pairs(d.badges) do
      local n = r and #addon.names(r, key) or 0
      if n > 0 then
        badge:SetText(n)
        badge:Show()
      else
        badge:Hide()
      end
    end
    if d.pending then
      local n = r and #addon.names(r, "pending") or 0
      d.pending.roll = r
      if n > 0 then
        d.pending:SetText(format("|cff%s%d|r", LABEL.pending.color, n))
        d.pending:Show()
      else
        d.pending:Hide()
      end
    end
  end
end

-- /glf test: a made-up roll, on a copy of the game's roll frame, so it looks like the real
-- one. Forever has no GroupLootFrameTemplate to build one from (2026-11-22: "Couldn't find
-- inherited node"), so the copy is cloned from GroupLootFrame1, part by part: every shown
-- texture (same atlas, or file and tex coords, same draw layer), font string and child
-- frame, with the same sizes and anchors, and the same keys (.Name, .IconFrame.Icon,
-- .LootButtonContainer.NeedButton...). Nothing of the game's runs on it. A click on a
-- button closes it, as the game does when you pick. Without GroupLootFrame1 there is
-- nothing to show the test on.
local testFrame -- nil: not built yet; false: nothing to copy
local TEST_ICON = "Interface\\Icons\\INV_Sword_04"
local TEST_ITEM = "Electrocutioner Leg"
local FRAME_TYPES = { Button = "Button", StatusBar = "StatusBar" }

-- A hidden frame reports 0x0 for parts sized by two anchors; those keep the anchors only.
local function copySize(c, o)
  local w, h = o:GetSize()
  if w and h and w > 0 and h > 0 then c:SetSize(w, h) end
end

local function cloneFrame(src, name)
  local map, made = {}, {}
  local function region(r, parent)
    if not r:IsShown() then return end
    local t, c = r:GetObjectType()
    if t == "Texture" then
      local layer, sub = r:GetDrawLayer()
      c = parent:CreateTexture(nil, layer, nil, sub)
      local atlas = r.GetAtlas and r:GetAtlas() -- no atlases on 3.3.5
      if atlas then
        c:SetAtlas(atlas)
      else
        c:SetTexture(r:GetTexture())
        c:SetTexCoord(r:GetTexCoord())
      end
      c:SetVertexColor(r:GetVertexColor())
      c:SetBlendMode(r:GetBlendMode())
    elseif t == "FontString" then
      c = parent:CreateFontString(nil, (r:GetDrawLayer()))
      local font = r.GetFontObject and r:GetFontObject()
      if font then c:SetFontObject(font) else c:SetFont(r:GetFont()) end
      c:SetJustifyH(r:GetJustifyH())
      c:SetJustifyV(r:GetJustifyV())
    else
      return
    end
    copySize(c, r)
    c:SetAlpha(r:GetAlpha())
    map[r] = c
    made[#made + 1] = r
  end
  local function frame(f, parent)
    local c = CreateFrame(FRAME_TYPES[f:GetObjectType()] or "Frame", parent == UIParent and name or nil, parent)
    copySize(c, f)
    map[f] = c
    made[#made + 1] = f
    local bar = f.GetStatusBarTexture and f:GetStatusBarTexture()
    if bar then
      c:SetStatusBarTexture(bar:GetTexture())
      c:SetStatusBarColor(f:GetStatusBarColor())
      c:SetMinMaxValues(0, 1)
      c:SetValue(1)
    end
    for _, r in ipairs({ f:GetRegions() }) do
      if r ~= bar then region(r, c) end
    end
    for _, child in ipairs({ f:GetChildren() }) do
      -- Not this addon's own number and "Pending" hung on the real frame.
      if child:IsShown() and child.glfOwn ~= true then frame(child, c) end
    end
  end
  frame(src, UIParent)
  -- Anchors and keys once everything exists: a part may hang on a later one (the
  -- Transmog button sits on the Greed button).
  for _, s in ipairs(made) do
    local c = map[s]
    if s ~= src then
      c:ClearAllPoints()
      for i = 1, s:GetNumPoints() do
        local p, rel, rp, x, y = s:GetPoint(i)
        local to = map[rel]
        if to then c:SetPoint(p, to, rp, x, y) end
      end
    end
    for k, v in pairs(s) do
      if type(k) == "string" and map[v] then c[k] = map[v] end
    end
    -- 3.3.5 names its parts "$parentName", "$parentIconFrame" and has no key for them:
    -- GroupLootFrame1Name becomes copy.Name.
    local sn, rn = s.GetName and s:GetName(), src.GetName and src:GetName()
    if s ~= src and sn and rn and sn:sub(1, #rn) == rn and #sn > #rn then
      map[src][sn:sub(#rn + 1)] = c
    end
  end
  return map[src]
end

local function makeTestFrame()
  if testFrame ~= nil then return testFrame end
  if type(GroupLootFrame1) ~= "table" then
    testFrame = false
    return false
  end
  local ok, f = pcall(cloneFrame, GroupLootFrame1, "GroupLootForeverTestFrame")
  if not ok then
    log("test frame copy failed: %s", f)
    testFrame = false
    return false
  end
  f:Hide()
  f:SetFrameStrata("DIALOG")
  -- Set before decorate() hooks OnEnter: SetScript would drop that hook.
  for key in pairs(BUTTONS) do
    local b = findButton(f, key)
    if b then
      b:SetScript("OnClick", function() f:Hide() end)
      b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(LABEL[key].label)
        GameTooltip:Show()
      end)
      b:SetScript("OnLeave", hideTooltip)
    end
  end
  -- The game shows Transmog or Greed in the same spot; the copy keeps Greed.
  local transmog = findButton(f, "transmog")
  if transmog then transmog:Hide() end
  local icon = type(f.IconFrame) == "table" and f.IconFrame.Icon or f.IconFrameIcon
  if type(icon) == "table" then icon:SetTexture(TEST_ICON) end
  if type(f.Name) == "table" then f.Name:SetText("|cff0070dd" .. TEST_ITEM .. "|r") end
  testFrame = f
  return f
end
-- Debug log: a frame's named parts (keys and child frames), each with its type, size,
-- anchor, and for textures the atlas or file. Up to `depth` levels down.
local DUMP_MAX = 300
function addon.dump(obj, path, depth)
  local lines = 0
  local seen = {}
  local function describe(o)
    local t = o:GetObjectType()
    local s = t
    if o.GetSize then s = s .. format(" %dx%d", o:GetSize()) end
    if o.GetNumPoints and o:GetNumPoints() > 0 then
      local p, rel, rp, x, y = o:GetPoint(1)
      s = s .. format(" %s>%s.%s %d,%d", tostring(p), rel and (rel.GetDebugName and rel:GetDebugName() or "?") or "nil",
        tostring(rp), x or 0, y or 0)
    end
    if t == "Texture" then
      s = s .. " atlas=" .. tostring(o.GetAtlas and o:GetAtlas()) .. " file=" .. tostring(o:GetTexture())
    elseif t == "FontString" then
      s = s .. " font=" .. tostring(o:GetFontObject() and o:GetFontObject():GetName())
    end
    if o.IsShown then s = s .. (o:IsShown() and " shown" or " hidden") end
    return s
  end
  local function walk(o, p, d)
    if seen[o] or lines >= DUMP_MAX then return end
    seen[o] = true
    lines = lines + 1
    local ok, s = pcall(describe, o)
    log("dump %s %s", p, ok and s or ("error " .. tostring(s)))
    if d <= 0 then return end
    for k, v in pairs(o) do
      if type(k) == "string" and type(v) == "table" and type(v.GetObjectType) == "function" then
        walk(v, p .. "." .. k, d - 1)
      end
    end
    -- Unnamed parts: regions (textures, font strings) and child frames.
    if o.GetRegions then
      for i, r in ipairs({ o:GetRegions() }) do walk(r, p .. ":region" .. i, 0) end
    end
    if o.GetChildren then
      for i, c in ipairs({ o:GetChildren() }) do walk(c, p .. ":child" .. i, d - 1) end
    end
  end
  if type(obj) ~= "table" then log("dump %s: missing", path) return end
  walk(obj, path, depth)
end

local TEST = {
  { "Thrall", "SHAMAN", 34, "need" }, { "Jaina", "MAGE", 33, "greed" },
  { "Uther", "PALADIN", 35, "pass" }, { "Valeera", "ROGUE", 32 }, { "Rexxar", "HUNTER", 31 },
}
local function testRoll()
  local r = { id = "test", name = TEST_ITEM, quality = 3,
    texture = TEST_ICON, who = {}, choice = {}, class = {}, level = {} }
  for _, t in ipairs(TEST) do
    r.who[t[1]], r.class[t[1]], r.level[t[1]], r.choice[t[1]] = true, t[2], t[3], t[4]
  end
  for _, x in ipairs(rolls) do
    if x.id == "test" then finish(x, "test again") break end
  end
  tinsert(rolls, r)
  after(TEST_TIME, function()
    if testFrame then testFrame:Hide() end
    finish(r, "test over")
  end)
  local f = makeTestFrame()
  if f then
    atRollFrames(f)
    f.rollID = "test"
    f:Show()
  end
  refresh()
end
addon.testRoll = testRoll

-- Events ----------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", function(_, event, ...)
  if event == "ADDON_LOADED" then
    if ... ~= "GroupLootForever" then return end
    GroupLootForeverDB = GroupLootForeverDB or {}
    GroupLootForeverDB.log = {}
    GroupLootForeverDB.point = nil -- the removed panel's position
    -- 3.3.5 has PARTY_MEMBERS_CHANGED and RAID_ROSTER_UPDATE, not GROUP_ROSTER_UPDATE.
    local roster = IsInGroup and { "GROUP_ROSTER_UPDATE" } or { "PARTY_MEMBERS_CHANGED", "RAID_ROSTER_UPDATE" }
    for _, e in ipairs({ "START_LOOT_ROLL", "CANCEL_LOOT_ROLL", "CANCEL_ALL_LOOT_ROLLS",
      "CHAT_MSG_LOOT", "LOOT_HISTORY_UPDATE_DROP", roster[1], roster[2] }) do
      -- An event the client lacks would raise an error when registered.
      if not pcall(events.RegisterEvent, events, e) then log("no event %s", e) end
    end
    -- After a /reload in the middle of a roll.
    if GetActiveLootRollIDs then
      for _, id in ipairs(GetActiveLootRollIDs() or {}) do startRoll(id) end
    end
  elseif event == "START_LOOT_ROLL" then
    startRoll(...)
    -- The game may open its frame for this roll after this handler: look again.
    after(0, refresh)
  elseif event == "CANCEL_LOOT_ROLL" then
    log("cancel roll %s", ...)
    refresh()
  elseif event == "CANCEL_ALL_LOOT_ROLLS" then
    for i = #rolls, 1, -1 do
      if rolls[i].id ~= "test" then finish(rolls[i], "cancel all") end
    end
  elseif event == "CHAT_MSG_LOOT" then
    onChat(...)
  elseif event == "LOOT_HISTORY_UPDATE_DROP" then
    local ok, err = pcall(onHistory, ...)
    if not ok then log("history error %s", err) end
  elseif event == "GROUP_ROSTER_UPDATE" or event == "PARTY_MEMBERS_CHANGED"
    or event == "RAID_ROSTER_UPDATE" then
    if not inGroup() then
      for i = #rolls, 1, -1 do
        if rolls[i].id ~= "test" then tremove(rolls, i) end
      end
    end
    refresh()
  end
end)

SLASH_GROUPLOOTFOREVER1 = "/glf"
SlashCmdList.GROUPLOOTFOREVER = function(msg)
  msg = strtrim(strlower(msg or ""))
  local say = function(t) DEFAULT_CHAT_FRAME:AddMessage("|cff40c0ffGroup Loot Forever:|r " .. t) end
  if msg == "test" then
    testRoll()
    say(testFrame and format("a test roll for %d seconds.", TEST_TIME)
      or "no roll frame of the game's to copy: roll for something once, then try again.")
  elseif msg == "dump" then
    -- The real roll frame and the test copy, part by part, into the debug log.
    addon.dump(GroupLootFrame1, "GroupLootFrame1", 3)
    addon.dump(GroupLootForeverTestFrame, "GroupLootForeverTestFrame", 3)
    addon.dump(GroupLootContainer, "GroupLootContainer", 0)
    say(GroupLootForeverDB.debug and "roll frames written to the debug log: /reload saves it."
      or "turn on /glf debug first.")
  elseif msg == "debug" then
    GroupLootForeverDB.debug = not GroupLootForeverDB.debug
    say("debug log " .. (GroupLootForeverDB.debug and "on: /reload saves it." or "off."))
  else
    say("/glf test (show a test roll), /glf debug (log for bug reports).")
  end
end
