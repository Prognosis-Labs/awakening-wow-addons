"""Later hides the popup and it stays hidden after a reload until something new comes in; Clear needs two clicks."""
import sys
exec(open("rr_gear_test.py").read().split("lua.execute(src.replace")[0])
lua.execute(r'''
function GetLootMethod() return "group", nil, nil end
function GetLootThreshold() return 2 end
function UnitExists() return false end
function UnitIsDead() return false end
rolls = {}
for i = 1, 6 do rolls[i] = { "|cnIQ3:|Hitem:" .. (2000 + i) .. "::::::::60|h[Item " .. i .. "]|h|r", 3 } end
function GetLootRollItemLink(id) return rolls[id][1] end
function GetLootRollItemInfo(id) return "tex", "name", 1, rolls[id][2] end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
function runTimersOnly() local guard = 0 while #timers > 0 and guard < 500 do local fn = table.remove(timers, 1) fn() guard = guard + 1 end end
''')
code = src.replace("local ADDON = ...", 'local ADDON = "RaidRelay"')
lua.execute(code)
g = lua.globals()
g.fire("ADDON_LOADED", "RaidRelay")
g.fire("ENCOUNTER_END", 1, "Rattlegore", 1, 5, 1)
for i in range(1, 3):
    g.fire("START_LOOT_ROLL", i, 60)
g.runTimersOnly()
pop = g.RaidRelayPopup
assert pop.shown
waiting = len(g.RaidRelayDB.pendingLines)
pop.later.OnClick(pop.later)                              # Later
assert not pop.shown and len(g.RaidRelayDB.pendingLines) == waiting and len(g.sent) == 0

# "log out and back in": same saved settings, fresh addon
saved = g.RaidRelayDB
lua.execute("RaidRelayPopup = nil")
lua.execute(code)
g.RaidRelayDB = saved
g.fire("ADDON_LOADED", "RaidRelay")
g.runTimersOnly()
assert g.RaidRelayPopup is None or not g.RaidRelayPopup.shown, "old lines offered again after login"

# something new drops: the popup comes back
g.fire("START_LOOT_ROLL", 3, 60)
g.runTimersOnly()
pop = g.RaidRelayPopup
assert pop.shown

# Clear: the first click only asks, the second throws the lines away
pop.clear.OnClick(pop.clear)
assert len(g.RaidRelayDB.pendingLines) > 0 and pop.clear.text == "Sure?", pop.clear.text
pop.clear.OnClick(pop.clear)
assert len(g.RaidRelayDB.pendingLines) == 0 and not pop.shown and len(g.sent) == 0
print("QUEUE OK")
