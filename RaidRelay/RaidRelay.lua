-- RaidRelay: passes the raid's boss drops and loot awards to guild chat in a fixed format, so the Awakening
-- loot bot reading the bridged guild-chat channel can open each drop and record who won it:
--   [LOOT] Source: [item] (id N)                 a boss drop (rare and better, or the quality picked in the menu)
--   [AWARD] [item] (id N) -> Name (Response) @T  an award: from Gargul's own award record (every award, whichever
--                                                window it came from; T is when Gargul recorded it), or from
--                                                Gargul's or RCLootCouncil's award line in raid chat
--   [OS] [item] (id N) -> Name                   that award was off spec (Gargul's own award record says so)
--   [DE] [item] (id N) by Name                   Gargul's "will be disenchanted by" line in raid chat
-- Drops and awards are all it sends. Attendance and consumables come from Warcraft Logs, and gear from
-- Blizzard's API, so RaidRelay doesn't track who is in the raid or what they wear (3.0.0).
local ADDON = ...
local PREFIX = "|cff59d6b2RaidRelay|r "
local DEFAULTS = { enabled = true, mode = "leader", party = false, rcAwards = true, gargulAwards = true, sendAwards = true, sendDE = true, sendOS = true,
                   drops = true, minQuality = 3, postSound = true , popup = true , hideLines = false }

local db
local announced = {}      -- [sourceGUID .. ":" .. itemID .. ":" .. slotIndex] = true
local pending = {}        -- [itemID] = count of announced copies not yet awarded
local recentAward = {}    -- [itemID .. ":" .. name] = GetTime() of the last award line we posted
local lastEncounter, lastEncounterAt = nil, 0
local bossBatchAt = nil   -- GetTime() of the first drop credited to the last boss (its corpse's loot)
local announcedAt = {}    -- [itemID] = GetTime() the drop was last posted from a roll or loot window
local rolled = {}         -- [itemID] = copies being rolled for (group loot / need before greed)
local rollChoice = {}     -- [itemID] = { [name] = "need" | "greed" }
local offSpec = {}          -- [itemID .. ":" .. name] = GetTime() Gargul recorded that award as off spec
local queue = {}            -- lines waiting for a click; the same table as db.pendingLines
local refreshMenu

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
BINDING_NAME_RAIDRELAY_POST = "Sync with the loot bot (send drops and awards)"

local function post(text)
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
  if not db.enabled then return false, "RaidRelay is turned off.", "Tick \"Relay drops and awards\" in this menu." end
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
local HIDE = { "^%[LOOT%] ", "^%[AWARD%] ", "^%[DE%] ", "^%[OS%] ", "^%[ROSTER%] ", "^%[CHANGE%] ", "^%[RAIDEND%] ", "^%[GEAR%] ", "^%[TEST%] RaidRelay" }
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

-- ---------- names ----------
local function shortName(name) return name and (name:match("^[^-]+")) end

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

local function postAward(link, id, who, response, ts)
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
  if not response and offSpec[key] and GetTime() - offSpec[key] < 120 then response = "OS" end
  if db.sendAwards == false then note("award not sent (Send awards is off): %s", who) return end
  post(("[AWARD] %s (id %d) -> %s%s%s"):format(link, id, who, response and (" (" .. response:gsub("[()]", "") .. ")") or "",
                                             ts and (" @%d"):format(ts) or ""))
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
  -- With master loot, "receives loot" only says whose bags it landed in: usually the loot master collecting
  -- everything to hand out later. Only Gargul's or RCLootCouncil's announcement is an award then.
  if lootMethod() then return end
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
  if db.sendAwards ~= false then post(("[AWARD] %s (id %d) -> %s (looted)"):format(link, id, shortName(who))) end
end

-- Gargul tells other addons about every award it records, whichever window it came from: the roll pane, the
-- Award window, loot council, or an item handed out from the bags. Its own chat lines don't cover all of those
-- (its guild-chat line only goes out when the winner is in the raid and their guild shows), so the award goes to
-- the bot from this record, with Gargul's off-spec flag on it and the time Gargul recorded it. Gargul's raid-chat
-- line for the same award comes a moment later and is skipped as already sent. With "Send awards" off, only an
-- [OS] line goes out, for Gargul's own guild-chat line to pair with.
local function onGargulAward(entry, edited)
  if not db or type(entry) ~= "table" then return end
  local link, who = entry.itemLink, entry.awardedTo
  if type(link) ~= "string" or type(who) ~= "string" or isSecret(link) or isSecret(who) then return end
  if not shouldRelay() or who:find("|", 1, true) then return end                        -- "||de||" is a disenchant
  if entry.timestamp and time() - entry.timestamp > 12 * 3600 then return end           -- an old award being synced
  local id = itemID(link)
  who = shortName(who)
  if not id or not who then return end
  local key = id .. ":" .. who
  local isOS = entry.OS == true and db.sendOS ~= false
  if db.sendAwards ~= false and db.gargulAwards then
    if edited then                                                                       -- the award went out already
      if isOS and not (offSpec[key] and GetTime() - offSpec[key] < 5) then
        offSpec[key] = GetTime()
        post(("[OS] %s (id %d) -> %s"):format(link, id, who))
      end
      return
    end
    if isOS then offSpec[key] = GetTime() end
    postAward(link, id, who, isOS and "OS" or nil, tonumber(entry.timestamp) or time())
    return
  end
  if not isOS or (offSpec[key] and GetTime() - offSpec[key] < 5) then return end
  offSpec[key] = GetTime()
  post(("[OS] %s (id %d) -> %s"):format(link, id, who))
end

-- The menu's "Resend recent awards" button: every award Gargul recorded in the last RESEND_HOURS hours, oldest
-- first, each with the time Gargul recorded it, so the bot can catch up on awards it missed. The bot skips any
-- award it already has (same item, same person, about the same time), so sending one twice does no harm.
local RESEND_HOURS = 36
local function resendAwards()
  local history = type(GargulDB) == "table" and type(GargulDB.AwardHistory) == "table" and GargulDB.AwardHistory
  if not history then say("|cffff5555Nothing resent:|r Gargul's award history isn't loaded on this character.") return 0 end
  if not IsInGuild() then say("|cffff5555Nothing resent:|r this character is not in a guild.") return 0 end
  local since, list = time() - RESEND_HOURS * 3600, {}
  for _, e in pairs(history) do
    if type(e) == "table" and type(e.itemLink) == "string" and type(e.awardedTo) == "string"
       and not e.awardedTo:find("|", 1, true) and tonumber(e.timestamp) and e.timestamp >= since and itemID(e.itemLink) then
      list[#list + 1] = e
    end
  end
  table.sort(list, function(a, b) return a.timestamp < b.timestamp end)
  for _, e in ipairs(list) do
    local id, who = itemID(e.itemLink), shortName(e.awardedTo)
    local os_ = e.OS == true and db.sendOS ~= false
    post(("[AWARD] %s (id %d) -> %s%s @%d"):format(e.itemLink, id, who, os_ and " (OS)" or "", e.timestamp))
  end
  note("resend: %d award(s) from Gargul's history", #list)
  if #list == 0 then say(("no Gargul awards in the last %d hours to resend."):format(RESEND_HOURS))
  else say(("%d award%s from the last %d hours queued. Press Sync to send them."):format(#list, #list == 1 and "" or "s", RESEND_HOURS)) end
  return #list
end

local function hookGargul()
  local events = type(Gargul) == "table" and Gargul.Events
  if type(events) ~= "table" or type(events.register) ~= "function" then return end
  for _, ev in ipairs({ "GL.ITEM_AWARDED", "GL.ITEM_AWARD_EDITED" }) do
    local ok, err = pcall(events.register, events, "RaidRelay" .. ev, ev, function(_, entry)
      local fine, why = pcall(onGargulAward, entry, ev == "GL.ITEM_AWARD_EDITED")                                       -- never break Gargul's own award
      if not fine then note("ERROR reading a Gargul award: %s", why) end
    end)
    if not ok then note("could not listen to Gargul: %s", err) return end
  end
  note("listening to Gargul's awards")
end

-- Award announcements in raid or party chat, from whichever loot addon the master looter uses:
--   RCLootCouncil: "<name> was awarded with <item> for <response>!"
--   Gargul:        "<item> was awarded to <name>. Congrats!"  (or "... to <name> for <response>. Congrats!")
local function onGroupChat(msg)
  if not msg or isSecret(msg) or not shouldRelay() then return end
  if msg:sub(1, 1) == "(" then return end            -- RC's "(Test) ..." and "(Change Award) ..." lines
  -- Gargul announces a disenchant in raid chat only, never in guild chat, so it's passed on even when awards aren't.
  -- Its chat lines start with a raid icon and "Gargul :", so this looks for the item anywhere in the line.
  if db.sendDE ~= false then
    local link, who = msg:match("(|c.-|h|r) will be disenchanted by (.+)$")
    local id = itemID(link)
    if id then
      if pending[id] then pending[id] = pending[id] > 1 and pending[id] - 1 or nil end
      post(("[DE] %s (id %d) by %s"):format(link, id, shortName((who:gsub("%s+$", "")))))
      return
    end
  end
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

-- ---------- text ----------
local QUALITY_LABEL = { [2] = "|cff1eff00Uncommon|r and better", [3] = "|cff0070ddRare|r and better", [4] = "|cffa335eeEpic|r only" }
-- Sync: the one press this client needs before addon lines can go to guild chat. It sends the waiting
-- drops and awards.
local function sync()
  if chatLocked() then
    say("can't sync during combat or a boss fight (WoW blocks addon chat then). Press Sync again once combat ends.")
    refreshPostButton()
    return
  end
  local sent = flush()
  local left = #queue
  local msg = sent > 0 and ("sent %d line%s to the loot bot"):format(sent, sent == 1 and "" or "s") or "nothing new to send"
  if left > 0 then msg = msg .. (" (%d more waiting: press Sync again)"):format(left) end
  say(msg .. ".")
  refreshPostButton()
end
RaidRelay_Sync = function() sync() end
RaidRelay_ResendAwards = function() return resendAwards() end   -- the menu's Resend recent awards button
RaidRelay_Flush = flush                         -- send waiting lines only (used by the tests)
function RaidRelay_PostNow() sync() end         -- the key binding

-- The popup: when new drops or awards are waiting and you're out of combat, a small box asks to post them.
-- Its Post button is a click, which is what this client needs to let the lines through.
local popup
-- How many waiting lines the popup has already offered. Saved, so logging in doesn't offer old lines again;
-- they stay in the menu's Sync button until sent or cleared.
local function offered() return db.promptedUpTo or 0 end
local function summary()
  local loot, award, de, os, other, boss = 0, 0, 0, 0, 0, nil
  for _, line in ipairs(queue) do
    if line:find("^%[LOOT%]") then
      loot = loot + 1
      boss = boss or line:match("^%[LOOT%] (.-):")
    elseif line:find("^%[AWARD%]") then award = award + 1
    elseif line:find("^%[DE%]") then de = de + 1
    elseif line:find("^%[OS%]") then os = os + 1
    else other = other + 1 end
  end
  local parts = {}
  if loot > 0 then parts[#parts + 1] = (boss and boss ~= "Trash" and (boss .. " dropped ") or "") .. loot .. (loot == 1 and " item" or " items") end
  if award > 0 then parts[#parts + 1] = award .. (award == 1 and " award" or " awards") end
  if de > 0 then parts[#parts + 1] = de .. (de == 1 and " disenchant" or " disenchants") end
  if os > 0 then parts[#parts + 1] = os .. " off-spec " .. (os == 1 and "award" or "awards") end
  if other > 0 then parts[#parts + 1] = other .. (other == 1 and " other line" or " other lines") end
  return table.concat(parts, ", "), loot + award + de + os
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
  if #queue > 0 then return ("%d line%s waiting. Press Sync to send them."):format(#queue, #queue == 1 and "" or "s") end
  return "Drops and awards go to the loot bot as they happen (press Sync when the box pops up)."
end

local function status()
  local ok, why, fix = relayState()
  if ok then say("|cff33ff99Ready.|r " .. sessionText())
  else say("|cffff5555Not relaying:|r " .. why .. " " .. fix) end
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
  menu:SetHeight(running and 672 or 236)
  menu.runBtn:SetText(running and "|cff33ff99> I run loot <|r" or "I run loot")
  menu.noRunBtn:SetText(running and "I don't run loot" or "|cff33ff99> I don't run loot <|r")
  if running then menu.runBtn:LockHighlight() menu.noRunBtn:UnlockHighlight() else menu.noRunBtn:LockHighlight() menu.runBtn:UnlockHighlight() end
  for _, c in ipairs(menu.checks) do
    c:SetChecked(db[c.key] and true or false)
    if c.key == "gargulAwards" or c.key == "rcAwards" then          -- these two only matter while awards are sent
      c:SetEnabled(db.sendAwards ~= false)
      c:SetAlpha(db.sendAwards ~= false and 1 or 0.45)
    end
  end
  menu.quality:SetText(QUALITY_LABEL[db.minQuality] or "?")
  menu.mode:SetText(MODES[running and db.mode or "leader"] or "?")
  menu.start:SetText(#queue > 0 and ("Sync now (" .. #queue .. " waiting)") or "Sync now")
  if menu.clearBtn and not armedButtons[menu.clearBtn] then menu.clearBtn:SetEnabled(#queue > 0) end
end

local function buildMenu()
  -- Same frame template as the Nameplates Info menu, which is known to work in this client.
  local f = CreateFrame("Frame", "RaidRelayMenu", UIParent, "BasicFrameTemplateWithInset")
  f:SetSize(400, 672)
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
  local function check_(key, text, y, parent, indent)
    local c = CreateFrame("CheckButton", nil, parent or full, "UICheckButtonTemplate")
    c:SetSize(24, 24) c:SetPoint("TOPLEFT", 16 + (indent or 0), y)
    c.key = key
    local s = c:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    s:SetPoint("LEFT", c, "RIGHT", 2, 0) s:SetText(text)
    c:SetScript("OnClick", function(self) db[key] = self:GetChecked() and true or false refreshMenu() end)
    f.checks[#f.checks + 1] = c
    return c
  end
  label("LOOT", -188)
  check_("enabled", "Relay drops and awards (sent to the bot when you Sync)", -200)
  check_("drops", "Send boss drops", -224)
  check_("sendAwards", "Send awards (who got what)", -248)
  check_("gargulAwards", "from Gargul (every award it records)", -272, nil, 24)
  check_("rcAwards", "from RCLootCouncil's announcements", -296, nil, 24)
  check_("sendDE", "Send disenchants (from Gargul)", -320)
  check_("sendOS", "Mark off-spec awards (from Gargul)", -344)
  label("Send drops that are", -380)
  f.quality = cycle(-380, function() db.minQuality = db.minQuality >= 4 and 2 or db.minQuality + 1 end)
  label("OTHER", -412)
  check_("party", "Also run in 5-player groups (for testing)", -424)
  -- the minimap checkbox is stored as "hide", so map it
  local function minimapBox(y, parent)
    local mm = check_("minimapShow", "Show minimap button", y, parent)
    mm:SetScript("OnClick", function() SlashCmdList.RAIDRELAY("minimap") refreshMenu() end)
  end
  minimapBox(-448)
  check_("popup", "Pop up a Sync box when drops or awards are waiting", -472)
  check_("postSound", "Play a coin sound with it", -496)
  check_("hideLines", "Hide RaidRelay's lines in my chat window", -520)
  -- the raider's view: just these two
  check_("hideLines", "Hide RaidRelay's lines in my chat window", -54, lite)
  minimapBox(-78, lite)

  f.start = button("Sync now", 175, "BOTTOMLEFT", 20, 46, function() sync() end)
  button("Resend recent awards", 175, "BOTTOMLEFT", 20, 16, function() resendAwards() end)
  button("Send test line", 175, "BOTTOMRIGHT", -20, 16, testLine)
  f.clearBtn = button("Clear waiting lines", 175, "BOTTOMRIGHT", -20, 46, function() end)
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
  elseif cmd == "sync" then sync()
  elseif cmd == "test" then testLine()
  elseif cmd == "status" then status()
  else say("/rr opens the menu. Everything is in there.") end
  if refreshMenu then refreshMenu() end
end

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
for _, ev in ipairs({ "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_ENABLED", "LOOT_OPENED", "START_LOOT_ROLL", "ADDON_RESTRICTION_STATE_CHANGED", "CHAT_MSG_LOOT", "ENCOUNTER_START", "ENCOUNTER_END",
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
    if not db.v300 then db.periodic, db.gearScan, db.session, db.nights, db.gear, db.gearPosted, db.lastScan, db.v300 = nil, nil, nil, nil, nil, nil, nil, true end   -- 3.0.0: drops and awards only
    if not db.uiV251 then db.postSound, db.syncButton, db.uiV251 = true, nil, true end   -- 2.5.1: coin sound, no floating button
    if not db.v340 then db.sendAwards, db.gargulAwards, db.v340 = true, true, true end   -- 3.4.0: awards come from Gargul's award record
    addChatFilter("CHAT_MSG_GUILD")
    db.pendingLines = db.pendingLines or {}
    if db.pendingSince and time() - db.pendingSince > 12 * 3600 and #db.pendingLines > 0 then
      note("dropped %d unposted line(s) older than 12 hours", #db.pendingLines)
      wipe(db.pendingLines)                     -- last night's drops would open stale loot cards
    end
    queue = db.pendingLines
    C_Timer.After(2, function() refreshPostButton() hookGargul() end)     -- by then every addon has loaded
    note("loaded RaidRelay %s", C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON, "Version") or "?")
    if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(60, function() refreshPostButton() end) end
  elseif not db then return
  elseif event == "LOOT_OPENED" then onLootOpened()
  elseif event == "START_LOOT_ROLL" then onLootRoll(a)
  elseif event == "PLAYER_REGEN_ENABLED" then C_Timer.After(0.5, function() refreshPostButton() end)
  elseif event == "GROUP_ROSTER_UPDATE" then refreshPostButton()
  elseif event == "ENCOUNTER_START" then note("encounter start: %s", b)
  elseif event == "ADDON_RESTRICTION_STATE_CHANGED" then
    note("restriction %s state %s", a, b)
    refreshPostButton()
  elseif event == "CHAT_MSG_LOOT" then onChatLoot(a)
  elseif event == "ENCOUNTER_END" then
    note("encounter end: %s success=%s", b, e)
    if e == 1 then
      local boss = isSecret(b) and "Boss" or b
      lastEncounter, lastEncounterAt, bossBatchAt = boss, GetTime(), nil
    end
  else
    onGroupChat(a)
  end
end)
