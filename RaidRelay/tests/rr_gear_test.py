"""Runs RaidRelay.lua against a fake WoW API (the other tests reuse this harness) and checks that 3.0.0
sends no attendance or gear lines: only drops and awards."""
import sys
from lupa import LuaRuntime

lua = LuaRuntime(unpack_returned_tuples=True)
src = open(sys.argv[1]).read()
lua.execute(r'''
sent, timers, events, chat = {}, {}, {}, {}
now = 1800000000
function time() return now end
function date(fmt, t) return "2026-11-26" end
function GetTime() return now end
C_Timer = { After = function(d, fn) table.insert(timers, fn) end, NewTicker = function() end }
function run_timers() local guard = 0 while #timers > 0 and guard < 500 do local fn = table.remove(timers, 1) fn() guard = guard + 1 end for _ = 1, 20 do if RaidRelay_Flush then RaidRelay_Flush() end end end   -- then press Post
SendChatMessage = function(text, ch) table.insert(sent, text) end
DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) table.insert(chat, m) end }
UIParent = {}
UISpecialFrames = {}
SlashCmdList = {}
function tinsert(t, v) table.insert(t, v) end
function IsInGuild() return true end
function IsInRaid() return true end
function IsInGroup() return true end
function UnitIsGroupLeader() return true end
function GetNumGroupMembers() return 3 end
names = { raid1 = "Prognosis", raid2 = "Xel", raid3 = "Faraway" }
function GetRaidRosterInfo(i) return names["raid" .. i] end
function UnitName(u) if u == "player" then return "Prognosis" end return names[u] end
function UnitIsUnit(a, b) return (a == "player" and b == "raid1") or (a == "raid1" and b == "player") or a == b end
function UnitIsConnected() return true end
function CanInspect(u) return true end
function CheckInteractDistance(u) return u ~= "raid3" end
function UnitAffectingCombat() return false end
function UnitGUID(u) return "guid-" .. u end
inspected = nil
function NotifyInspect(u) inspected = u table.insert(timers, function() fire("INSPECT_READY", "guid-" .. u) end) end
function ClearInspectPlayer() end
gearOf = { player = { [1] = 111, [11] = 211, [12] = 212, [16] = 316 }, raid2 = { [1] = 121, [5] = 125 } }
function GetInventoryItemID(u, slot) local g = gearOf[u] or {} return g[slot] end
function GetInventoryItemLink() return nil end
local handlers = {}
local function widget()
  local f = { shown = false }
  return setmetatable(f, { __index = function(t, k)
    if k == "RegisterEvent" then return function() end end
    if k == "SetScript" then return function(self, s, fn) if s == "OnEvent" then handlers[#handlers + 1] = fn end self[s] = fn end end
    if k == "IsShown" then return function(self) return self.shown end end
    if k == "Show" then return function(self) self.shown = true end end
    if k == "Hide" then return function(self) self.shown = false end end
    if k == "SetText" then return function(self, v) self.text = v end end
    if k == "CreateAnimationGroup" or k == "CreateAnimation" or k == "CreateFontString" or k == "CreateTexture" then return function() return widget() end end
    return function() end
  end })
end
function CreateFrame(kind, name) local f = widget() if name then _G[name] = f end return f end
function fire(ev, ...) for _, h in ipairs(handlers) do h(nil, ev, ...) end end
''')
lua.execute(src.replace("local ADDON = ...", 'local ADDON = "RaidRelay"'))
g = lua.globals()
g.fire("ADDON_LOADED", "RaidRelay")
for cmd in ("gear", "start", "check", "end", "sync"):          # old commands do nothing that posts
    g.SlashCmdList.RAIDRELAY(cmd)
g.fire("ENCOUNTER_END", 1, "Pyroguard Emberseer", 1, 10, 1)
g.fire("GROUP_LEFT")
g.run_timers()
g.RaidRelay_Sync()
sent = [g.sent[i] for i in range(1, len(g.sent) + 1)]
assert not any(x.startswith(("[ROSTER]", "[CHANGE]", "[RAIDEND]", "[GEAR]")) for x in sent), sent
assert g.RaidRelayDB.gearScan is None and g.RaidRelayDB.periodic is None
print("NO ATTENDANCE OK")
