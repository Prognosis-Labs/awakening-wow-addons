"""Runs RaidRelay.lua against a fake WoW API and checks the gear scan."""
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
g.SlashCmdList.RAIDRELAY("gear")
g.run_timers()
sent = [g.sent[i] for i in range(1, len(g.sent) + 1)]
print("\n".join(sent))
assert sent[0] == "[GEAR] Prognosis: 1=111 2=0 3=0 5=0 6=0 7=0 8=0 9=0 10=0 11=211 12=212 13=0 14=0 15=0 16=316 17=0 18=0", sent[0]
assert sent[1].startswith("[GEAR] Xel: 1=121 2=0 3=0 5=125"), sent[1]
assert len(sent) == 2                       # Faraway out of range
# second scan: Xel swaps a ring in; only the ring pair is posted
g.gearOf.raid2[11] = 999
g.RaidRelayDB.lastScan = None
g.SlashCmdList.RAIDRELAY("gear")
g.run_timers()
sent = [g.sent[i] for i in range(1, len(g.sent) + 1)]
assert sent[2] == "[GEAR] Xel: 11=999 12=0", sent[2:]
assert len(sent) == 3
chat = [g.chat[i] for i in range(1, len(g.chat) + 1)]
print(chat[-1])
print("OK")

# automatic triggers: a fresh profile, start the night, then someone joins
lua.execute("RaidRelayDB = nil; sent = {}; names.raid3 = nil; function GetNumGroupMembers() return names.raid3 and 3 or 2 end")
g.fire("ADDON_LOADED", "RaidRelay")
assert g.RaidRelayDB.gearScan == False
g.RaidRelayDB.gearScan = True
g.SlashCmdList.RAIDRELAY("start")
g.run_timers()
sent = [g.sent[i] for i in range(1, len(g.sent) + 1)]
assert sent[0].startswith("[ROSTER]") and not any(x.startswith("[GEAR]") for x in sent), sent   # waits for a boss
lua.execute('names.raid3 = "Early"; gearOf.raid3 = { [1] = 555 }; function CheckInteractDistance() return true end; now = now + 300')
g.SlashCmdList.RAIDRELAY("check")      # someone joins before the first boss: not scanned yet
g.run_timers()
sent = [g.sent[i] for i in range(1, len(g.sent) + 1)]
assert not any(x.startswith("[GEAR]") for x in sent), sent
g.fire("ENCOUNTER_END", 1, "Pyroguard Emberseer", 1, 10, 1)   # first boss kill: everyone, in raid gear
g.run_timers()
sent = [g.sent[i] for i in range(1, len(g.sent) + 1)]
assert sum(x.startswith("[GEAR]") for x in sent) == 3, sent
g.fire("ENCOUNTER_END", 2, "Solakar Flamewreath", 1, 10, 1)   # later kills: no rescan
g.run_timers()
assert len(g.sent) == len(sent) or not any(g.sent[i].startswith("[GEAR]") for i in range(len(sent) + 1, len(g.sent) + 1))
lua.execute('names.raid3 = nil; gearOf.raid3 = nil')
g.SlashCmdList.RAIDRELAY("check")
g.run_timers()
sent = [g.sent[i] for i in range(1, len(g.sent) + 1)]
lua.execute('names.raid3 = "Newbie"; gearOf.raid3 = { [1] = 777 }; function CheckInteractDistance() return true end; now = now + 600')
g.SlashCmdList.RAIDRELAY("check")
g.run_timers()
new = [g.sent[i] for i in range(len(sent) + 1, len(g.sent) + 1)]
assert new[0].startswith("[CHANGE]") and new[1].startswith("[GEAR] Newbie: 1=777") and len(new) == 2, new
g.SlashCmdList.RAIDRELAY("end")
g.run_timers()
tail = [g.sent[i] for i in range(len(sent) + len(new) + 1, len(g.sent) + 1)]
assert any(x.startswith("[RAIDEND]") for x in tail) and not any(x.startswith("[GEAR]") for x in tail), tail   # nobody changed
print("AUTO OK")
