-- RaidRelay (replaces LootRelay and AttendanceRelay): records who is in the raid through the night,
-- the boss drops and the loot awards, and posts them to guild chat
-- in a fixed format, so a Discord bot reading the bridged guild-chat channel can work out
-- attendance (including people who came late or left early) and compare it with signups.
--
--   [ROSTER] <label> (1/2): Name, Name, ... @<unix time> <relayer>   everyone in the raid, at the first check of the night
--   [CHANGE] <label>: +Joined, -Left @<unix time> <relayer>          only when the raid changed since the last check
--   [RAIDEND] <night> @<unix time> <relayer>                         the raid night is over
-- The relayer's name keeps two raids running at the same time apart.
--
-- A check runs at every boss kill and, optionally, every 20 minutes. Nothing is posted when
-- nobody joined or left. Everything is also kept in RaidRelayDB.nights.
--
-- It also passes loot on, so the bot can suggest who should get each item while the council decides:
--   [LOOT] Source: [item] (id N)                 when the master looter opens a boss (rare and better)
--   [AWARD] [item] (id N) -> Name (Response)     RCLootCouncil's award line from raid chat (stock settings)
-- Drops are posted by whoever is master looter and runs this addon, even if someone else relays attendance.
--
-- And what raiders are wearing, so the bot doesn't suggest an item someone already has or has beaten:
--   [GEAR] Name: 1=12345 5=16726 11=0 ...        inventory slot = item ID (0 = empty), changed slots only
-- The relayer inspects everyone in range at the night's first boss kill (raid gear, not offspec), anyone who joins later, and everyone
-- again when the night ends. Inspecting is silent; a line goes to guild chat only for a raider whose gear
-- changed since the bot last heard about them (the very first scan sends everyone's full set once).

local ADDON = ...
local PREFIX = "|cff59d6b2RaidRelay|r "
local DEFAULTS = { enabled = true, mode = "leader", party = false, periodic = true, rcAwards = true, gargulAwards = true,
                   drops = true, minQuality = 3, gearScan = false, postSound = true , popup = true , hideLines = false }
local CHECK_EVERY = 20 * 60       -- seconds between timed checks
local KEEP_NIGHTS = 20

local db
local announced = {}      -- [sourceGUID .. ":" .. itemID .. ":" .. slotIndex] = true
local pending = {}        -- [itemID] = count of announced copies not yet awarded
local recentAward = {}    -- [itemID .. ":" .. name] = GetTime() of the last award line we posted
local lastEncounter, lastEncounterAt = nil, 0
local bossBatchAt = nil   -- GetTime() of the first drop credited to the last boss (its corpse's loot)
local announcedAt = {}    -- [itemID] = GetTime() the drop was last posted from a roll or loot window
local rolled = {}         -- [itemID] = copies being rolled for (group loot / need before greed)
local rollChoice = {}     -- [itemID] = { [name] = "need" | "greed" }
local queue = {}            -- lines waiting for a click; the same table as db.pendingLines
local refreshMenu, refreshTonight

local function say(msg) DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. msg) end

-- This client restricts addons during boss encounters (and Mythic+ and rated PvP): they can't post in chat,
-- and item links and names can come through as hidden "secret" values. Lines wait until the restriction lifts.
local function isSecret(v) return issecretvalue and v ~= nil and issecretvalue(v) or false end

-- A short log of what RaidRelay saw (kept in the saved settings, so it can be read after a /reload).
local function note(fmt, ...)
  if not db then return end
  local args = { ... }
  for i = 1, select("#", ...) do
    local v = args[i]
    args[i] = isSecret(v) and "<hidden>" or tostring(v)
  end
  db.debugLog = db.debugLog or {}
  local okFmt, line = pcall(string.format, fmt, (unpack or table.unpack)(args))
  table.insert(db.debugLog, date("%H:%M:%S") .. " " .. (okFmt and line or fmt))
  while #db.debugLog > 150 do table.remove(db.debugLog, 1) end
end

local function chatLocked()
  if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown then
    local ok, locked = pcall(C_ChatInfo.InChatMessagingLockdown)
    if ok and locked then return true end
  end
  if C_RestrictedActions and C_RestrictedActions.IsAddOnRestrictionActive and Enum and Enum.AddOnRestrictionType then
    for name, value in pairs(Enum.AddOnRestrictionType) do
      if name ~= "Map" then                          -- chat still works inside instances; not in combat or encounters
        local ok, active = pcall(C_RestrictedActions.IsAddOnRestrictionActive, value)
        if ok and active then return true end
      end
    end
  end
  return false
end

-- Run fn once chat is unlocked (checks every second, gives up waiting after 10 minutes and runs it anyway).
local function whenFree(fn, tries)
  tries = tries or 0
  if chatLocked() and tries < 600 then
    C_Timer.After(1, function() whenFree(fn, tries + 1) end)
  else
    fn()
  end
end

local function sendGuild(text)
  local fn = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
  local ok, err = pcall(fn, text, "GUILD")
  if not ok then say("could not post to guild chat: " .. tostring(err)) note("send failed: %s", err) end
end

-- This client only lets addons post in guild chat straight from a click or key press (a line sent from a timer
-- or an event is silently dropped), so lines wait in a queue (kept across reloads) and go out when you click
-- the Post button or press the Post key. One click sends up to MAX_PER_CLICK lines.
local MAX_PER_CLICK = 12
local refreshPostButton = function() end

local function flush()
  if not queue[1] then return 0 end
  if chatLocked() then
    say("guild chat is locked for addons right now (combat or a boss fight). Press Sync again once combat ends.")
    return 0
  end
  local n = 0
  while queue[1] and n < MAX_PER_CLICK do
    local text = table.remove(queue, 1)
    note("sent: %s", (text:gsub("|c[^|]*|H", "|H")):sub(1, 110))
    sendGuild(text)
    n = n + 1
  end
  refreshPostButton()
  return n
end

-- For the key binding (Key Bindings > AddOns > RaidRelay) and Bindings.xml.
BINDING_HEADER_RAIDRELAY = "RaidRelay"
BINDING_NAME_RAIDRELAY_POST = "Sync with the loot bot (send drops, awards, attendance, gear)"

local function tonight() return date("%Y-%m-%d", time() - 6 * 3600) end

local function nightLog(night)
  db.nights = db.nights or {}
  local n = db.nights[night]
  if not n then
    n = { lines = {}, people = {} }
    db.nights[night] = n
    local keys = {}
    for k in pairs(db.nights) do keys[#keys + 1] = k end
    table.sort(keys)
    for i = 1, #keys - KEEP_NIGHTS do db.nights[keys[i]] = nil end
  end
  return n
end

local function post(text, keep)
  if keep then
    local lines = nightLog(tonight()).lines
    if #lines < 400 then lines[#lines + 1] = text end
  end
  if not queue[1] then db.pendingSince = time() end
  queue[#queue + 1] = text
  refreshPostButton()
end

-- Returns the loot method ("master", "group", ...) and whether the player is the master looter.
local function lootMethod()
  local method, partyID, raidID
  if C_PartyInfo and C_PartyInfo.GetLootMethod then
    method, partyID, raidID = C_PartyInfo.GetLootMethod()
  elseif GetLootMethod then
    method, partyID, raidID = GetLootMethod()
  end
  local master = method == "master" or (Enum and Enum.LootMethod and method == Enum.LootMethod.Masterlooter)
  if not master then return false, false, method end
  if raidID then return true, UnitIsUnit("raid" .. raidID, "player") end
  return true, partyID == 0
end

-- Returns true, or false plus the one thing that is stopping the relay and how to fix it.
local function relayState()
  if not db.enabled then return false, "RaidRelay is turned off.", "Tick \"Track attendance\" in this menu." end
  if not IsInGuild() then return false, "This character is not in a guild.", "Lines go to guild chat, so a guild is required." end
  if not IsInRaid() then
    if not IsInGroup() then return false, "You are not in a group.", "It starts when you are in a raid." end
    if not db.party then return false, "You are in a 5-player group, not a raid.", "Tick \"Also run in 5-player groups\" to test in dungeons." end
  end
  if db.mode == "never" then return false, "Relaying is off on this character.", "\"Who relays\" is set to \"Nobody\"; it only hides RaidRelay's lines in chat." end
  if db.mode == "always" then return true end
  if db.mode == "leader" then
    if UnitIsGroupLeader("player") then return true end
    return false, "You are not the group leader.", "Who relays is set to \"Group leader\". Only one person should relay."
  end
  local master, isMe = lootMethod()
  if not master then return false, "Loot is not set to Master Looter.", "Set loot to Master Looter, or change \"Who relays\"." end
  if not isMe then return false, "Someone else is the master looter.", "Who relays is set to \"Master looter\"." end
  return true
end

local function shouldRelay() return (relayState()) end

-- ---------- hiding RaidRelay's lines in chat ----------
-- Like Questie: a chat filter hides RaidRelay's own guild-chat lines in this player's chat window. The lines
-- still go to guild chat (and from there to Discord); only people running RaidRelay stop seeing them.
local HIDE = { "^%[LOOT%] ", "^%[AWARD%] ", "^%[ROSTER%] ", "^%[CHANGE%] ", "^%[RAIDEND%] ", "^%[GEAR%] ", "^%[TEST%] RaidRelay" }
local function hideFilter(_, _, msg)
  if not db or db.hideLines == false or type(msg) ~= "string" or isSecret(msg) then return false end
  for _, p in ipairs(HIDE) do
    if msg:find(p) then return true end
  end
  return false
end

local function addChatFilter(event, tries)
  local add = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
  if not add then return end
  local ok, err = pcall(add, event, hideFilter)
  if not ok and tostring(err):find("CreateSecureFiltersArray") and (tries or 0) < 50 then
    C_Timer.After(0.1, function() addChatFilter(event, (tries or 0) + 1) end)   -- the chat frames aren't ready yet
  elseif not ok then
    note("chat filter failed: %s", err)
  end
end

-- ---------- attendance ----------
local function shortName(name) return name and (name:match("^[^-]+")) end

local function currentRoster()
  local set, n = {}, 0
  if IsInRaid() then
    for i = 1, GetNumGroupMembers() do
      local name = shortName(GetRaidRosterInfo(i))
      if name then set[name] = true n = n + 1 end
    end
  elseif IsInGroup() then
    set[UnitName("player")] = true n = 1
    for i = 1, GetNumGroupMembers() - 1 do
      local name = shortName(UnitName("party" .. i))
      if name then set[name] = true n = n + 1 end
    end
  end
  return set, n
end

local function sorted(set)
  local t = {}
  for name in pairs(set) do t[#t + 1] = name end
  table.sort(t)
  return t
end

-- Break a list of names into chat lines that stay under the 255 character limit.
local function chunks(names, room)
  local lines, cur = {}, ""
  for _, name in ipairs(names) do
    if #cur + #name + 2 > room and cur ~= "" then lines[#lines + 1] = cur cur = "" end
    cur = cur == "" and name or (cur .. ", " .. name)
  end
  if cur ~= "" then lines[#lines + 1] = cur end
  return lines
end

local function session()
  local s = db.session
  if s and s.night == tonight() then return s end
  return nil
end

-- Keep each person's time in the raid tonight, for the "Tonight" window.
local function track(now, roster)
  local people = nightLog(tonight()).people
  for name in pairs(roster) do
    local p = people[name]
    if not p then p = { total = 0 } people[name] = p end
    if not p.since then p.since = now end
  end
  for name, p in pairs(people) do
    if p.since and not roster[name] then
      p.total = p.total + (now - p.since)
      p.since = nil
    end
  end
end

-- Compare the raid with what was last posted and post the difference. Returns what happened.
local maybeScan, startScan
local function check(label, manual, bossKill)
  local ok, why = relayState()
  if not ok then
    if manual then say("|cffff5555Not posted:|r " .. why) end
    return "blocked"
  end
  local now = time()
  local roster, count = currentRoster()
  if count == 0 then return "empty" end
  label = (label or "Check"):gsub("[:@]", " ")
  local s = session()
  local result, joined
  if not s then
    s = { night = tonight(), started = now, posted = {} }
    db.session = s
    nightLog(s.night).started = now
    local lines = chunks(sorted(roster), 170)
    for i, line in ipairs(lines) do
      post(("[ROSTER] %s (%d/%d): %s @%d %s"):format(label, i, #lines, line, now, UnitName("player")), true)
    end
    result = "started"
  else
    local changes = {}
    for _, name in ipairs(sorted(roster)) do
      if not s.posted[name] then
        changes[#changes + 1] = "+" .. name
        joined = joined or {}
        joined[name] = true
      end
    end
    for _, name in ipairs(sorted(s.posted)) do if not roster[name] then changes[#changes + 1] = "-" .. name end end
    if #changes > 0 then
      for _, line in ipairs(chunks(changes, 170)) do
        post(("[CHANGE] %s: %s @%d %s"):format(label, line, now, UnitName("player")), true)
      end
      result = "changed"
    else
      result = "same"
    end
  end
  s.posted, s.lastCheck, s.ended = roster, now, nil
  local log = nightLog(s.night)
  log.ended = nil
  track(now, roster)
  if manual then
    say(result == "started" and ("raid night started with " .. count .. " in the raid.")
      or result == "changed" and "posted who joined and left."
      or "nobody has joined or left since the last check, so nothing was posted.")
  end
  if refreshMenu then refreshMenu() end
  if refreshTonight then refreshTonight() end
  maybeScan(s, joined, bossKill)
  return result
end

local function endNight(manual, leftGroup)
  local s = session()
  if not s or s.ended then
    if manual then say("there is no raid night running.") end
    return
  end
  if not leftGroup then check(lastEncounter or "End") end
  local now = time()
  s.ended, s.lastCheck = now, now
  local log = nightLog(s.night)
  log.ended = now
  track(now, {})                      -- everyone's time stops here
  post(("[RAIDEND] %s @%d %s"):format(s.night, now, UnitName("player")), true)
  if not leftGroup and db.gearScan then C_Timer.After(5, function() startScan(false) end) end   -- loot equipped tonight
  if manual then say("raid night ended and posted.") end
  if refreshMenu then refreshMenu() end
  if refreshTonight then refreshTonight() end
end

local function onTick()
  refreshPostButton()
  if not db or not db.periodic then return end
  local s = session()
  if not s or s.ended then return end
  if time() - (s.lastCheck or 0) >= CHECK_EVERY then check("Check") end
end

-- ---------- loot (optional) ----------
-- Only the boss corpse's own loot is credited to the boss: the first batch of drops after the kill (all of a
-- corpse's rolls start within seconds of each other). Anything later, such as trash blues, is "Trash".
local function sourceName()
  local now = GetTime()
  if lastEncounter then
    if bossBatchAt then
      if now - bossBatchAt <= 8 then return lastEncounter end
    elseif now - lastEncounterAt < 240 then
      bossBatchAt = now
      return lastEncounter
    end
  end
  if UnitExists("target") and UnitIsDead("target") then
    local name = UnitName("target")
    if name and not isSecret(name) then return name end
  end
  return "Trash"
end

local function itemID(link) return link and tonumber(link:match("item:(%d+)")) end

-- Drops come from the relayer's client: with master loot, from the loot window they open; with group loot or
-- need before greed, from the roll every member's client starts (so the relayer doesn't have to open the corpse).
local function dropRelayOK()
  if not db.enabled or not db.drops or not IsInGuild() then return false end
  if not IsInRaid() and not (db.party and IsInGroup()) then return false end
  if shouldRelay() then return true end
  local master, isMe = lootMethod()
  return master and isMe
end

-- Group loot and need before greed: items at or above the loot threshold are rolled for. Every group member's
-- client gets START_LOOT_ROLL for those, so they're reported from there, not from whoever opens the corpse.
local function rollMethod()
  local master, _, method = lootMethod()
  if master then return false end
  local L = Enum and Enum.LootMethod
  return method == "group" or method == "needbeforegreed" or (L and (method == L.Group or method == L.Needbeforegreed)) or false
end

local function onLootOpened(tries)
  if not tries then note("loot window: %d items, relay ok=%s", GetNumLootItems(), dropRelayOK()) end
  if not dropRelayOK() then return end
  local hidden = false
  local source = sourceName()
  local byRoll = rollMethod()
  local threshold = GetLootThreshold and GetLootThreshold() or 2
  for slot = 1, GetNumLootItems() do
    local link = GetLootSlotLink(slot)
    local _, _, _, _, quality = GetLootSlotInfo(slot)
    if isSecret(link) or isSecret(quality) then hidden, link, quality = true, nil, nil end
    local id = itemID(link)
    if id and quality and quality >= db.minQuality and not (byRoll and quality >= threshold) then
      local guid = GetLootSourceInfo and GetLootSourceInfo(slot) or "?"
      if isSecret(guid) then guid = "?" end
      local key = tostring(guid) .. ":" .. id .. ":" .. slot
      if not announced[key] then
        announced[key] = true
        pending[id] = (pending[id] or 0) + 1
        announcedAt[id] = GetTime()
        post(("[LOOT] %s: %s (id %d)"):format(source, link, id))
      end
    end
  end
  if hidden and (tries or 0) < 15 and GetNumLootItems() > 0 then
    C_Timer.After(1, function() onLootOpened((tries or 0) + 1) end)   -- links hidden during the encounter
  end
end

local function onLootRoll(rollID, tries)
  if not tries then note("roll %s started; relay ok=%s", rollID, dropRelayOK()) end
  if not dropRelayOK() or not GetLootRollItemLink then return end
  local link = GetLootRollItemLink(rollID)
  local _, _, _, quality = GetLootRollItemInfo(rollID)
  if not tries or isSecret(link) then note("roll %s: link %s quality %s (try %s)", rollID, link, quality, tries or 0) end
  if not link or isSecret(link) or isSecret(quality) then          -- hidden during the encounter: try again
    if (tries or 0) < 120 then C_Timer.After(1, function() onLootRoll(rollID, (tries or 0) + 1) end) end
    return
  end
  local id = itemID(link)
  if not id or not quality or quality < db.minQuality then return end
  local key = "roll:" .. tostring(rollID)
  if announced[key] then return end
  announced[key] = true
  pending[id] = (pending[id] or 0) + 1
  announcedAt[id] = GetTime()
  rolled[id] = (rolled[id] or 0) + 1
  rollChoice[id] = rollChoice[id] or {}
  post(("[LOOT] %s: %s (id %d)"):format(sourceName(), link, id))
end

local function postAward(link, id, who, response)
  local key = id .. ":" .. who
  if recentAward[key] and GetTime() - recentAward[key] < 120 then return end   -- the other source already reported it
  recentAward[key] = GetTime()
  if pending[id] then pending[id] = pending[id] > 1 and pending[id] - 1 or nil end
  if rolled[id] then
    local choice = rollChoice[id] and rollChoice[id][who]
    response = response or ((choice or "group loot") .. " roll")
    rolled[id] = rolled[id] > 1 and rolled[id] - 1 or nil
    if not rolled[id] then rollChoice[id] = nil end
  end
  post(("[AWARD] %s (id %d) -> %s%s"):format(link, id, who, response and (" (" .. response:gsub("[()]", "") .. ")") or ""))
end

-- Turn the client's "%s receives loot: %s." strings into Lua patterns.
local function toPattern(fmt)
  return "^" .. fmt:gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0"):gsub("%%s", "(.+)") .. "$"
end
local P_OTHER = toPattern(LOOT_ITEM or "%s receives loot: %s.")
local P_SELF = toPattern(LOOT_ITEM_SELF or "You receive loot: %s.")
local P_WON = toPattern(LOOT_ROLL_WON or "%s won: %s")
local P_YOU_WON = toPattern(LOOT_ROLL_YOU_WON or "You won: %s")
local P_CHOICES = {
  { toPattern(LOOT_ROLL_NEED or "%s has selected Need for: %s"), "need" },
  { toPattern(LOOT_ROLL_GREED or "%s has selected Greed for: %s"), "greed" },
}
local P_CHOICES_SELF = {
  { toPattern(LOOT_ROLL_NEED_SELF or "You have selected Need for: %s"), "need" },
  { toPattern(LOOT_ROLL_GREED_SELF or "You have selected Greed for: %s"), "greed" },
}

-- "Name has selected Need for: [item]" lines, so a roll's award says whether it was won on need or greed.
local function noteRollChoice(msg)
  for _, p in ipairs(P_CHOICES) do
    local who, link = msg:match(p[1])
    local id = itemID(link)
    if who and id and rollChoice[id] then rollChoice[id][shortName(who)] = p[2] return true end
  end
  for _, p in ipairs(P_CHOICES_SELF) do
    local link = msg:match(p[1])
    local id = itemID(link)
    if id and rollChoice[id] then rollChoice[id][UnitName("player")] = p[2] return true end
  end
end

-- RCLootCouncil's Group Loot mode (Forever): everyone running RC passes, the leader wins every roll, and RC runs
-- the council and announces the real winner. The leader's own roll win is not an award then; RC's line is.
local function rcHandlesGroupLoot()
  local ace = LibStub and LibStub("AceAddon-3.0", true)
  local rc = ace and ace:GetAddon("RCLootCouncil", true)
  return rc and rc.enabled and rc.handleLoot and rc.isMasterLooter and true or false
end

local onBossLoot
local function onChatLoot(msg)
  if isSecret(msg) then note("loot chat line hidden") return end
  if not dropRelayOK() then return end
  if not next(pending) then return onBossLoot(msg) end
  if noteRollChoice(msg) then return end
  local who, link
  link = msg:match(P_SELF) or msg:match(P_YOU_WON)          -- "You won: x" before "x won: y", which it also matches
  if link then who = UnitName("player")
  else
    who, link = msg:match(P_OTHER)
    if not who then who, link = msg:match(P_WON) end
  end
  local id = itemID(link)
  if id and not pending[id] then return onBossLoot(msg) end
  if not id or not pending[id] then return end
  if rolled[id] and who == UnitName("player") and rcHandlesGroupLoot() then return end   -- RC will announce the winner
  postAward(link, id, shortName(who))
end

-- Backup for loot that never showed a roll or a loot window to the relayer (personal loot, free-for-all, round
-- robin, below the roll threshold): "Name receives loot: [item]" within 3 minutes of a boss kill is posted as
-- the drop and its award.
onBossLoot = function(msg)
  if not lastEncounter or GetTime() - lastEncounterAt > 180 then return end
  if rollMethod() or lootMethod() then return end       -- group loot and master loot report drops themselves
  local who, link = msg:match(P_OTHER)
  if not who then
    link = msg:match(P_SELF)
    who = link and UnitName("player")
  end
  local id = itemID(link)
  if not id or (announcedAt[id] and GetTime() - announcedAt[id] < 600) then return end   -- already posted from a roll
  local quality = select(3, GetItemInfo(link))
  if isSecret(quality) or not quality or quality < db.minQuality then return end
  local key = "chat:" .. id .. ":" .. shortName(who) .. ":" .. lastEncounterAt
  if announced[key] then return end
  announced[key] = true
  note("backup: %s looted %s from %s", who, link, lastEncounter)
  post(("[LOOT] %s: %s (id %d)"):format(lastEncounter, link, id))
  post(("[AWARD] %s (id %d) -> %s (looted)"):format(link, id, shortName(who)))
end

-- Award announcements in raid or party chat, from whichever loot addon the master looter uses:
--   RCLootCouncil: "<name> was awarded with <item> for <response>!"
--   Gargul:        "<item> was awarded to <name>. Congrats!"  (or "... to <name> for <response>. Congrats!")
local function onGroupChat(msg)
  if not msg or isSecret(msg) or not shouldRelay() then return end
  if msg:sub(1, 1) == "(" then return end            -- RC's "(Test) ..." and "(Change Award) ..." lines
  if db.gargulAwards then
    local link, rest = msg:match("^%s*(|c.-|h|r) was awarded to (.-)%.%s*Congrats!%s*$")
    local id = itemID(link)
    if id and rest then
      local who, response = rest:match("^(.-) for (.+)$")
      who = who or rest
      if response and response:match("^%d+ points$") then response = "DKP " .. response end
      postAward(link, id, shortName(who), response)
      return
    end
  end
  if db.rcAwards then
    local who, link, response = msg:match("^(.-) was awarded with (.+) for (.-)!%s*$")
    local id = itemID(link)
    if who and id then postAward(link, id, shortName(who), response) end
  end
end

-- ---------- gear ----------
-- Inventory slots worth tracking: everything but shirt (4) and tabard (19).
local GEAR_SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18 }
local PAIRS = { [11] = 12, [12] = 11, [13] = 14, [14] = 13 }     -- rings and trinkets are sent together
local scan = nil          -- the scan in progress: { units = {...}, i = n, done = n, skipped = n, waiting = unit }

local function readGear(unit)
  local items, any = {}, false
  for _, slot in ipairs(GEAR_SLOTS) do
    local id = GetInventoryItemID(unit, slot)
    if isSecret(id) then return nil end                             -- hidden right now: try this raider later
    id = id or itemID(GetInventoryItemLink(unit, slot)) or 0
    items[slot] = id
    if id ~= 0 then any = true end
  end
  return any and items or nil       -- all empty means the inspect data hadn't arrived
end

-- Post what changed since the bot last heard about this raider.
local function postGear(name, items)
  db.gear = db.gear or {}
  db.gearPosted = db.gearPosted or {}
  db.gear[name] = { ts = time(), items = items }
  local before = db.gearPosted[name] or {}
  local changed = {}
  for _, slot in ipairs(GEAR_SLOTS) do
    if (before[slot] or -1) ~= items[slot] then
      changed[slot] = true
      if PAIRS[slot] then changed[PAIRS[slot]] = true end
    end
  end
  local parts = {}
  for _, slot in ipairs(GEAR_SLOTS) do
    if changed[slot] then parts[#parts + 1] = slot .. "=" .. (items[slot] or 0) end
  end
  if #parts == 0 then return false end
  post(("[GEAR] %s: %s"):format(name, table.concat(parts, " ")))
  db.gearPosted[name] = items
  return true
end

local function scanText()
  if scan then return ("Scanning gear: %d of %d done..."):format(scan.done, #scan.units) end
  if not db.lastScan then return "No gear scan yet tonight." end
  return ("Last gear scan %s: %d scanned, %d out of range."):format(date("%H:%M", db.lastScan.at), db.lastScan.done, db.lastScan.skipped)
end

local scanNext
local function finishScan(manual)
  db.lastScan = { at = time(), done = scan.done, skipped = scan.skipped, posted = scan.posted }
  if manual then
    say(("gear scan done: %d scanned, %d with changes (press Sync to send them), %d out of range or offline. Stand closer and scan again for the rest.")
      :format(scan.done, scan.posted, scan.skipped))
  end
  scan = nil
  if refreshMenu then refreshMenu() end
end

scanNext = function()
  if not scan then return end
  if scan.waiting then                      -- the last inspect never came back
    scan.skipped = scan.skipped + 1
    scan.waiting = nil
    if ClearInspectPlayer then ClearInspectPlayer() end
  end
  scan.i = scan.i + 1
  local unit = scan.units[scan.i]
  if not unit then finishScan(scan.manual) return end
  if UnitIsUnit(unit, "player") then
    local items = readGear("player")
    if items then scan.done = scan.done + 1 if postGear(shortName(UnitName("player")), items) then scan.posted = scan.posted + 1 end end
    C_Timer.After(0.2, scanNext)
    return
  end
  local busy = (InspectFrame and InspectFrame:IsShown()) or UnitAffectingCombat("player")
  if busy or not UnitIsConnected(unit) or not CanInspect(unit) or not CheckInteractDistance(unit, 1) then
    scan.skipped = scan.skipped + 1
    C_Timer.After(0.1, scanNext)
    return
  end
  scan.waiting, scan.guid = unit, UnitGUID(unit)
  NotifyInspect(unit)
  local mine = scan
  C_Timer.After(3, function() if scan == mine and scan.waiting == unit then scanNext() end end)
end

local function onInspectReady(guid)
  if not scan or not scan.waiting or guid ~= scan.guid then return end
  local unit = scan.waiting
  local items = readGear(unit)
  scan.waiting = nil
  if ClearInspectPlayer then ClearInspectPlayer() end
  if items then
    scan.done = scan.done + 1
    if postGear(shortName(UnitName(unit)), items) then scan.posted = scan.posted + 1 end
  else
    scan.skipped = scan.skipped + 1
  end
  C_Timer.After(1.5, scanNext)               -- inspects are throttled by the server
end

startScan = function(manual, only, force)
  if scan then if manual then say("a gear scan is already running.") end return end
  local ok, why = relayState()
  if not ok then if manual then say("|cffff5555Gear not scanned:|r " .. why) end return end
  if not manual and not force and not db.gearScan then return end
  local units = {}
  if IsInRaid() then
    for i = 1, GetNumGroupMembers() do
      local unit = "raid" .. i
      if not only or only[shortName(UnitName(unit)) or ""] then units[#units + 1] = unit end
    end
  else
    units[1] = "player"
    for i = 1, GetNumGroupMembers() - 1 do units[#units + 1] = "party" .. i end
  end
  scan = { units = units, i = 0, done = 0, skipped = 0, posted = 0, manual = manual }
  if manual then say(("scanning gear of %d raiders (inspects everyone in range)..."):format(#units)) end
  if refreshMenu then refreshMenu() end
  scanNext()
end

-- Scan when the night starts (everyone) and when people join (just them).
-- The night's first gear scan waits for the first boss kill, when everyone is in their raid gear (not the
-- offspec, farming or travel gear they might wear at the start). After that, people who join are scanned as
-- they join, and everyone again when the night ends.
maybeScan = function(s, joined, bossKill)
  if not db.gearScan or scan then return end
  if not s.gearScanned then
    if bossKill then
      s.gearScanned = true
      C_Timer.After(5, function() startScan(false) end)        -- after the roster lines
    end
  elseif joined then
    C_Timer.After(5, function() startScan(false, joined) end)
  end
end

-- ---------- text ----------
local QUALITY_LABEL = { [2] = "|cff1eff00Uncommon|r and better", [3] = "|cff0070ddRare|r and better", [4] = "|cffa335eeEpic|r only" }
-- Sync: the one press that does everything this client only allows from a click. It checks who's in the raid
-- (joins and leaves since the last check), sends every waiting line (drops, awards, attendance, gear), and
-- starts a gear scan if the last one is over 10 minutes old; that scan's changes go up with the next Sync.
local function sync()
  if chatLocked() then
    say("can't sync during combat or a boss fight (WoW blocks addon chat then). Press Sync again once combat ends.")
    refreshPostButton()
    return
  end
  local ok = relayState()
  if ok then check("Sync", false) end
  local sent = flush()
  local left = #queue
  local msg = sent > 0 and ("sent %d line%s to the loot bot"):format(sent, sent == 1 and "" or "s") or "nothing new to send"
  if left > 0 then msg = msg .. (" (%d more waiting: press Sync again)"):format(left) end
  local recent = db.lastScan and db.lastScan.at and time() - db.lastScan.at < 600
  if ok and not scan and not recent then
    startScan(false, nil, true)
    if scan then msg = msg .. "; gear scan started, its changes go up with your next Sync" end
  end
  say(msg .. ".")
  refreshPostButton()
end
RaidRelay_Sync = function() sync() end
RaidRelay_Flush = flush                         -- send waiting lines only (used by the tests)
function RaidRelay_PostNow() sync() end         -- the key binding

-- The popup: when new drops or awards are waiting and you're out of combat, a small box asks to post them.
-- Its Post button is a click, which is what this client needs to let the lines through.
local popup
-- How many waiting lines the popup has already offered. Saved, so logging in doesn't offer old lines again;
-- they stay in the menu's Sync button until sent or cleared.
local function offered() return db.promptedUpTo or 0 end
local function summary()
  local loot, award, other, boss = 0, 0, 0, nil
  for _, line in ipairs(queue) do
    if line:find("^%[LOOT%]") then
      loot = loot + 1
      boss = boss or line:match("^%[LOOT%] (.-):")
    elseif line:find("^%[AWARD%]") then award = award + 1
    else other = other + 1 end
  end
  local parts = {}
  if loot > 0 then parts[#parts + 1] = (boss and boss ~= "Trash" and (boss .. " dropped ") or "") .. loot .. (loot == 1 and " item" or " items") end
  if award > 0 then parts[#parts + 1] = award .. (award == 1 and " award" or " awards") end
  if other > 0 then parts[#parts + 1] = other .. (other == 1 and " attendance/gear line" or " attendance/gear lines") end
  return table.concat(parts, ", "), loot + award
end

local function clearQueue()
  local n = #queue
  wipe(queue)
  db.promptedUpTo = 0
  note("cleared %d waiting line(s)", n)
  say(("cleared %d waiting line%s. Nothing was sent."):format(n, n == 1 and "" or "s"))
  refreshPostButton()
end

-- A button that needs a second click within 4 seconds: the first click asks "Sure?".
local armedButtons = {}
local function confirmClick(button, label, action)
  button:SetScript("OnClick", function(self)
    if armedButtons[self] then
      armedButtons[self] = nil self:SetText(label) action()
    else
      armedButtons[self] = true self:SetText("Sure?")
      C_Timer.After(4, function() if armedButtons[self] then armedButtons[self] = nil self:SetText(label) end end)
    end
  end)
end

local function showPopup()
  if not popup then
    local p = CreateFrame("Frame", "RaidRelayPopup", UIParent, "BackdropTemplate")
    popup = p
    p:SetSize(330, 84)
    p:SetFrameStrata("DIALOG")
    p:SetMovable(true) p:EnableMouse(true) p:SetClampedToScreen(true)
    p:RegisterForDrag("LeftButton")
    p:SetScript("OnDragStart", p.StartMoving)
    p:SetScript("OnDragStop", function(self)
      self:StopMovingOrSizing()
      local point, _, rel, x, y = self:GetPoint()
      db.popupPos = { point, rel, x, y }
    end)
    if p.SetBackdrop then
      p:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
                      tile = true, tileSize = 32, edgeSize = 24, insets = { left = 6, right = 6, top = 6, bottom = 6 } })
    end
    local pos = db.popupPos
    if pos then p:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else p:SetPoint("TOP", UIParent, "TOP", 0, -180) end
    p.title = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    p.title:SetPoint("TOP", 0, -14) p.title:SetText("RaidRelay")
    p.text = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    p.text:SetPoint("TOP", 0, -32) p.text:SetWidth(305)
    local function btn(label, x, tip)
      local b = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
      b:SetSize(92, 22) b:SetPoint("BOTTOM", x, 12) b:SetText(label)
      b:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_BOTTOM") GameTooltip:SetText(tip, nil, nil, nil, nil, true) GameTooltip:Show() end)
      b:SetScript("OnLeave", function() GameTooltip:Hide() end)
      return b
    end
    p.post = btn("Sync", -100, "Send these to guild chat for the loot bot.")
    p.post:SetScript("OnClick", function() sync() if not queue[1] then p:Hide() end end)
    local later = btn("Later", 0, "Hide this. It comes back when something new drops; the menu's Sync button sends these any time.")
    later:SetScript("OnClick", function() db.promptedUpTo = #queue p:Hide() end)
    p.later = later
    p.clear = btn("Clear", 100, "Throw these lines away without sending them. Click twice.")
    confirmClick(p.clear, "Clear", function() clearQueue() p:Hide() end)
  end
  local text = summary()
  popup.text:SetText(text .. ".\nSync with the loot bot?")
  if not popup:IsShown() then
    popup:Show()
    local sound = SOUNDKIT and (SOUNDKIT.LOOT_WINDOW_COIN_SOUND or SOUNDKIT.MAP_PING)
    if db.postSound ~= false and PlaySound and sound then pcall(PlaySound, sound) end
  end
end

-- One place to look: the popup offers waiting drops and awards; the menu's "Sync now" button sends anything.
refreshPostButton = function()
  local n = #queue
  if n == 0 then
    if popup then popup:Hide() end
    db.promptedUpTo = 0
  else
    local locked = chatLocked()
    if offered() > n then db.promptedUpTo = n end
    if not locked and db.popup ~= false and n > offered() then
      local _, important = summary()
      if important > 0 then showPopup() end
      db.promptedUpTo = n
    elseif popup and popup:IsShown() and not locked then
      popup.text:SetText(summary() .. ".\nSync with the loot bot?")
    end
  end
  if refreshMenu then refreshMenu() end
end

local MODES = { leader = "Group leader", ml = "Master looter", always = "Anyone running it", never = "Nobody (never send)" }
local MODE_ORDER = { "leader", "ml", "always" }   -- "never" is the "I don't run loot" switch at the top of the menu

local function testLine()
  if not IsInGuild() then say("|cffff5555Not sent:|r this character is not in a guild.") return end
  post(("[TEST] RaidRelay test line from %s @%d"):format(UnitName("player"), time()))
  flush()
  say("sent a test line to guild chat. Check that it shows up in the Discord guild-chat channel.")
end

local function sessionText()
  local s = session()
  if not s then return "No raid night running. It starts at the first boss kill, or press Start raid night." end
  local n = 0
  for _ in pairs(s.posted) do n = n + 1 end
  if s.ended then return ("Tonight's raid ended at %s. A boss kill or Start raid night resumes it."):format(date("%H:%M", s.ended)) end
  return ("Raid night running since %s. %d in the raid at the last check (%s)."):format(date("%H:%M", s.started), n, date("%H:%M", s.lastCheck or s.started))
end

local function status()
  local ok, why, fix = relayState()
  if ok then say("|cff33ff99Ready.|r " .. sessionText())
  else say("|cffff5555Not relaying:|r " .. why .. " " .. fix) end
end

-- ---------- "Tonight" window ----------
local tonightWin

local function tonightText()
  local log = db.nights and db.nights[tonight()]
  if not log or not log.started then return "Nothing has been tracked tonight yet." end
  local now = log.ended or time()
  local span = math.max(1, now - log.started)
  local rows = {}
  for name, p in pairs(log.people) do
    local secs = p.total + (p.since and (now - p.since) or 0)
    rows[#rows + 1] = { name = name, share = math.min(1, secs / span), here = p.since ~= nil }
  end
  table.sort(rows, function(a, b) if a.share ~= b.share then return a.share > b.share end return a.name < b.name end)
  local out = { ("Raid night %s, %d minutes so far%s.\n"):format(tonight(), math.floor(span / 60), log.ended and " (ended)" or "") }
  for _, r in ipairs(rows) do
    local color = r.share >= 0.85 and "|cff33ff99" or (r.share >= 0.5 and "|cffffd100" or "|cffff7777")
    out[#out + 1] = ("%s%3d%%|r  %s%s"):format(color, math.floor(r.share * 100 + 0.5), r.name, (r.here or log.ended) and "" or "  |cff999999(left)|r")
  end
  return table.concat(out, "\n")
end

local function buildTonight()
  local f = CreateFrame("Frame", "RaidRelayTonight", UIParent, "BasicFrameTemplateWithInset")
  f:SetSize(330, 440)
  f:SetPoint("CENTER", 350, 0)
  f:SetFrameStrata("DIALOG")
  f:SetMovable(true) f:EnableMouse(true) f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving) f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f:SetClampedToScreen(true)
  tinsert(UISpecialFrames, "RaidRelayTonight")
  local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  title:SetPoint("TOP", 0, -5) title:SetText("Tonight's attendance")

  local scroll = CreateFrame("ScrollFrame", "RaidRelayTonightScroll", f, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 14, -34) scroll:SetPoint("BOTTOMRIGHT", -34, 48)
  local box = CreateFrame("EditBox", nil, scroll)
  box:SetMultiLine(true) box:SetAutoFocus(false) box:SetFontObject("GameFontHighlightSmall")
  box:SetWidth(270)
  box:SetScript("OnEscapePressed", box.ClearFocus)
  scroll:SetScrollChild(box)
  f.box = box

  f.showLines = false
  local toggle = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  toggle:SetSize(190, 22) toggle:SetPoint("BOTTOMLEFT", 14, 16)
  toggle:SetScript("OnClick", function() f.showLines = not f.showLines refreshTonight() end)
  f.toggle = toggle
  local hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  hint:SetPoint("LEFT", toggle, "RIGHT", 8, 0) hint:SetWidth(100) hint:SetJustifyH("LEFT")
  f.hint = hint
  f:Hide()
  return f
end

refreshTonight = function()
  local f = tonightWin
  if not f or not f:IsShown() then return end
  if f.showLines then
    local log = db.nights and db.nights[tonight()]
    f.box:SetText(log and #log.lines > 0 and table.concat(log.lines, "\n") or "No lines have been posted tonight.")
    f.toggle:SetText("Show attendance")
    f.hint:SetText("Ctrl+A, Ctrl+C")
    f.box:SetFocus() f.box:HighlightText()
  else
    f.box:SetText(tonightText())
    f.toggle:SetText("Show posted lines to copy")
    f.hint:SetText("")
    f.box:ClearFocus()
  end
end

local function toggleTonight()
  if not tonightWin then
    local ok, result = pcall(buildTonight)
    if not ok then say("|cffff5555The attendance window failed to open.|r Please send this line to Claude: " .. tostring(result)) return end
    tonightWin = result
  end
  if tonightWin:IsShown() then tonightWin:Hide() else tonightWin:Show() refreshTonight() end
end

-- ---------- options menu ----------
local menu

refreshMenu = function()
  if not menu or not menu:IsShown() then return end
  local ok, why, fix = relayState()
  if ok then
    menu.state:SetText("|cff33ff99Ready|r")
    menu.detail:SetText(sessionText())
  else
    menu.state:SetText("|cffff5555Not relaying|r")
    menu.detail:SetText(why .. "\n|cffaaaaaa" .. fix .. "|r")
  end
  db.minimapShow = not db.minimapHide
  local running = db.mode ~= "never"
  if running then menu.full:Show() menu.lite:Hide() else menu.full:Hide() menu.lite:Show() end
  menu:SetHeight(running and 760 or 236)
  menu.runBtn:SetText(running and "|cff33ff99> I run loot <|r" or "I run loot")
  menu.noRunBtn:SetText(running and "I don't run loot" or "|cff33ff99> I don't run loot <|r")
  if running then menu.runBtn:LockHighlight() menu.noRunBtn:UnlockHighlight() else menu.noRunBtn:LockHighlight() menu.runBtn:UnlockHighlight() end
  for _, c in ipairs(menu.checks) do c:SetChecked(db[c.key] and true or false) end
  menu.quality:SetText(QUALITY_LABEL[db.minQuality] or "?")
  menu.mode:SetText(MODES[running and db.mode or "leader"] or "?")
  local s = session()
  menu.start:SetText(#queue > 0 and ("Sync now (" .. #queue .. " waiting)") or (s and not s.ended) and "Sync now" or "Start raid night")
  if menu.clearBtn and not armedButtons[menu.clearBtn] then menu.clearBtn:SetEnabled(#queue > 0) end
  menu.gear:SetText(scanText())
end

local function buildMenu()
  -- Same frame template as the Nameplates Info menu, which is known to work in this client.
  local f = CreateFrame("Frame", "RaidRelayMenu", UIParent, "BasicFrameTemplateWithInset")
  f:SetSize(400, 760)
  f:SetPoint("CENTER")
  f:SetFrameStrata("DIALOG")
  f:SetToplevel(true)
  f:SetMovable(true) f:EnableMouse(true) f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving) f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f:SetClampedToScreen(true)
  tinsert(UISpecialFrames, "RaidRelayMenu") -- Escape closes it

  local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  title:SetPoint("TOP", 0, -5) title:SetText("RaidRelay")

  -- The big switch: running loot shows everything below; not running loot shows only what a raider needs.
  local function bigButton(text, point, x, onClick)
    local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b:SetSize(176, 28) b:SetPoint("TOP" .. point, x, -30) b:SetText(text)
    b:SetScript("OnClick", function() onClick() refreshMenu() end)
    return b
  end
  f.runBtn = bigButton("I run loot", "LEFT", 20, function() if db.mode == "never" then db.mode = "leader" end end)
  f.noRunBtn = bigButton("I don't run loot", "RIGHT", -20, function() db.mode = "never" end)

  local lite = CreateFrame("Frame", nil, f)
  lite:SetPoint("TOPLEFT", 0, -64) lite:SetPoint("BOTTOMRIGHT")
  f.lite = lite
  local liteText = lite:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  liteText:SetPoint("TOPLEFT", 20, -8) liteText:SetWidth(360) liteText:SetJustifyH("LEFT")
  liteText:SetText("Your copy never sends anything. The raid leader's copy does the relaying for the loot bot.")

  -- Everything for whoever runs loot. Offsets below are inside this frame, which starts under the switch.
  local full = CreateFrame("Frame", nil, f)
  full:SetPoint("TOPLEFT", 0, -34) full:SetPoint("BOTTOMRIGHT")
  f.full = full

  local head = full:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  head:SetPoint("TOPLEFT", 20, -40) head:SetText("STATUS")
  f.state = full:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
  f.state:SetPoint("TOPLEFT", 20, -54)
  f.detail = full:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.detail:SetPoint("TOPLEFT", 20, -76) f.detail:SetWidth(360) f.detail:SetJustifyH("LEFT") f.detail:SetJustifyV("TOP")
  f.detail:SetHeight(44)

  local function label(text, y)
    local s = full:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    s:SetPoint("TOPLEFT", 20, y) s:SetText(text)
  end
  local function cycle(y, onClick)
    local b = CreateFrame("Button", nil, full, "UIPanelButtonTemplate")
    b:SetSize(200, 22) b:SetPoint("TOPLEFT", 180, y + 5)
    b:SetScript("OnClick", function() onClick() refreshMenu() end)
    return b
  end
  local function button(text, w, point, x, y, onClick)
    local b = CreateFrame("Button", nil, full, "UIPanelButtonTemplate")
    b:SetSize(w, 24) b:SetPoint(point, x, y) b:SetText(text)
    b:SetScript("OnClick", function() onClick() refreshMenu() end)
    return b
  end

  label("Who relays", -130)
  f.mode = cycle(-130, function()
    for i, m in ipairs(MODE_ORDER) do if m == db.mode then db.mode = MODE_ORDER[i % #MODE_ORDER + 1] break end end
  end)

  f.checks = {}
  local function check_(key, text, y, parent)
    local c = CreateFrame("CheckButton", nil, parent or full, "UICheckButtonTemplate")
    c:SetSize(24, 24) c:SetPoint("TOPLEFT", 16, y)
    c.key = key
    local s = c:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    s:SetPoint("LEFT", c, "RIGHT", 2, 0) s:SetText(text)
    c:SetScript("OnClick", function(self) db[key] = self:GetChecked() and true or false refreshMenu() end)
    f.checks[#f.checks + 1] = c
    return c
  end
  label("ATTENDANCE", -188)
  check_("enabled", "Track attendance (sent to the bot when you Sync)", -200)
  check_("periodic", "Also check every 20 minutes, not only at boss kills", -224)
  label("LOOT", -258)
  check_("gargulAwards", "Pass on Gargul's award announcements", -270)
  check_("rcAwards", "Pass on RCLootCouncil's award announcements", -294)
  check_("drops", "Announce boss drops (for the bot's suggestions)", -318)
  label("Announce drops that are", -354)
  f.quality = cycle(-354, function() db.minQuality = db.minQuality >= 4 and 2 or db.minQuality + 1 end)
  label("GEAR", -384)
  check_("gearScan", "Scan gear automatically (first boss kill, joiners, raid end)", -396)
  f.gear = full:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.gear:SetPoint("TOPLEFT", 44, -422) f.gear:SetWidth(330) f.gear:SetJustifyH("LEFT")
  label("OTHER", -444)
  check_("party", "Also run in 5-player groups (for testing)", -456)
  -- the minimap checkbox is stored as "hide", so map it
  local function minimapBox(y, parent)
    local mm = check_("minimapShow", "Show minimap button", y, parent)
    mm:SetScript("OnClick", function() SlashCmdList.RAIDRELAY("minimap") refreshMenu() end)
  end
  minimapBox(-480)
  check_("popup", "Pop up a Sync box when drops or awards are waiting", -504)
  check_("postSound", "Play a coin sound with it", -528)
  check_("hideLines", "Hide RaidRelay's lines in my chat window", -552)
  -- the raider's view: just these two
  check_("hideLines", "Hide RaidRelay's lines in my chat window", -54, lite)
  minimapBox(-78, lite)

  f.start = button("Start raid night", 175, "BOTTOMLEFT", 20, 46, function() sync() end)
  button("End raid night", 175, "BOTTOMRIGHT", -20, 46, function() endNight(true) flush() end)
  button("Tonight's attendance", 175, "BOTTOMLEFT", 20, 16, toggleTonight)
  f.scanBtn = button("Scan raid gear now", 175, "BOTTOMLEFT", 20, 76, function() startScan(true) end)
  button("Send test line", 175, "BOTTOMRIGHT", -20, 16, testLine)
  f.clearBtn = button("Clear waiting lines", 175, "BOTTOMRIGHT", -20, 76, function() end)
  confirmClick(f.clearBtn, "Clear waiting lines", function() clearQueue() refreshMenu() end)

  f:SetScript("OnShow", refreshMenu)
  for _, ev in ipairs({ "GROUP_ROSTER_UPDATE", "PARTY_LOOT_METHOD_CHANGED", "PLAYER_GUILD_UPDATE" }) do
    pcall(f.RegisterEvent, f, ev) -- an event this client doesn't have must not break the menu
  end
  f:SetScript("OnEvent", refreshMenu)
  f:Hide()
  return f
end

local function toggleMenu()
  if not menu then
    -- If the menu can't be built, say why in chat; a silent failure is impossible to fix from a description.
    local ok, result = pcall(buildMenu)
    if not ok then
      say("|cffff5555The menu failed to open.|r Please send this line to Claude: " .. tostring(result))
      status()
      return
    end
    menu = result
  end
  if menu:IsShown() then menu:Hide() else menu:Show() refreshMenu() end
end

-- Everything here is also a button or checkbox in the menu.
SLASH_RAIDRELAY1, SLASH_RAIDRELAY2 = "/raidrelay", "/rr"
SlashCmdList.RAIDRELAY = function(input)
  local cmd = (input or ""):lower():match("^(%S*)")
  if cmd == "" or cmd == "menu" or cmd == "options" then toggleMenu() return
  elseif cmd == "on" or cmd == "off" then db.enabled = cmd == "on" status()
  elseif cmd == "start" or cmd == "check" then check(lastEncounter or "Raid start", true)
  elseif cmd == "end" then endNight(true)
  elseif cmd == "tonight" then toggleTonight()
  elseif cmd == "test" then testLine()
  elseif cmd == "gear" or cmd == "scan" then startScan(true)
  elseif cmd == "status" then status()
  else say("/rr opens the menu. Everything is in there.") end
  if refreshMenu then refreshMenu() end
end

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
for _, ev in ipairs({ "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_ENABLED", "LOOT_OPENED", "START_LOOT_ROLL", "ADDON_RESTRICTION_STATE_CHANGED", "CHAT_MSG_LOOT", "ENCOUNTER_START", "ENCOUNTER_END", "GROUP_LEFT", "INSPECT_READY",
                      "CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER", "CHAT_MSG_RAID_WARNING",
                      "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_INSTANCE_CHAT_LEADER" }) do
  pcall(f.RegisterEvent, f, ev)   -- skip any event this client doesn't have
end
local handle
local errorsShown = 0
f:SetScript("OnEvent", function(self, event, ...)
  local ok, err = pcall(handle, self, event, ...)
  if not ok then
    note("ERROR in %s: %s", event, err)
    if errorsShown < 3 then
      errorsShown = errorsShown + 1
      say("|cffff5555error|r in " .. event .. ": " .. tostring(err))
    end
  end
end)
handle = (function(_, event, a, b, _, _, e)
  if event == "ADDON_LOADED" then
    if a ~= ADDON then return end
    RaidRelayDB = RaidRelayDB or {}
    db = RaidRelayDB
    for k, v in pairs(DEFAULTS) do if db[k] == nil then db[k] = v end end
    if not db.dropsDefaultV11 then db.drops = true db.dropsDefaultV11 = true end -- 1.1.0: drops on by default
    if not db.uiV251 then db.postSound, db.syncButton, db.uiV251 = true, nil, true end   -- 2.5.1: coin sound, no floating button
    addChatFilter("CHAT_MSG_GUILD")
    db.pendingLines = db.pendingLines or {}
    if db.pendingSince and time() - db.pendingSince > 12 * 3600 and #db.pendingLines > 0 then
      note("dropped %d unposted line(s) older than 12 hours", #db.pendingLines)
      wipe(db.pendingLines)                     -- last night's drops would open stale loot cards
    end
    queue = db.pendingLines
    C_Timer.After(2, function() refreshPostButton() end)
    note("loaded RaidRelay %s", C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON, "Version") or "?")
    if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(60, onTick) end
  elseif not db then return
  elseif event == "LOOT_OPENED" then onLootOpened()
  elseif event == "START_LOOT_ROLL" then onLootRoll(a)
  elseif event == "PLAYER_REGEN_ENABLED" then C_Timer.After(0.5, function() refreshPostButton() end)
  elseif event == "GROUP_ROSTER_UPDATE" then refreshPostButton()
  elseif event == "ENCOUNTER_START" then note("encounter start: %s", b)
  elseif event == "ADDON_RESTRICTION_STATE_CHANGED" then
    note("restriction %s state %s", a, b)
    refreshPostButton()
  elseif event == "INSPECT_READY" then onInspectReady(a)
  elseif event == "CHAT_MSG_LOOT" then onChatLoot(a)
  elseif event == "ENCOUNTER_END" then
    note("encounter end: %s success=%s", b, e)
    if e == 1 then
      local boss = isSecret(b) and "Boss" or b
      lastEncounter, lastEncounterAt, bossBatchAt = boss, GetTime(), nil
      whenFree(function() check(boss, false, true) end)         -- after the encounter's chat lockdown
    end
  elseif event == "GROUP_LEFT" then
    local s = session()
    if s and not s.ended and db.enabled then endNight(false, true) end
  else
    onGroupChat(a)
  end
end)
