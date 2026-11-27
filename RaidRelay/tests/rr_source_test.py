"""Only the boss corpse's loot is credited to the boss; later drops (trash blues) are 'Trash'."""
import sys
exec(open("rr_gear_test.py").read().split("lua.execute(src.replace")[0])
lua.execute(r'''
function GetLootMethod() return "group", nil, nil end
function GetLootThreshold() return 2 end
function UnitExists() return false end
function UnitIsDead() return false end
rolls = {}
for i = 1, 4 do rolls[i] = { "|cnIQ3:|Hitem:" .. (2000 + i) .. "::::::::60|h[Item " .. i .. "]|h|r", 3 } end
function GetLootRollItemLink(id) return rolls[id][1] end
function GetLootRollItemInfo(id) return "tex", "name", 1, rolls[id][2] end
''')
lua.execute(src.replace("local ADDON = ...", 'local ADDON = "RaidRelay"'))
g = lua.globals()
g.fire("ADDON_LOADED", "RaidRelay")
g.RaidRelayDB.party = True
g.fire("ENCOUNTER_END", 1, "Mekgineer Thermaplugg", 1, 5, 1)
lua.execute("now = now + 20")      # the group loots the boss 20 seconds later: both items roll together
g.fire("START_LOOT_ROLL", 1, 60)
lua.execute("now = now + 1")
g.fire("START_LOOT_ROLL", 2, 60)
lua.execute("now = now + 60")      # a trash pack a minute later drops a blue
g.fire("START_LOOT_ROLL", 3, 60)
g.run_timers()
sent = [g.sent[i] for i in range(1, len(g.sent) + 1)]
loot = [x for x in sent if x.startswith("[LOOT]")]
print("\n".join(loot))
assert loot[0].startswith("[LOOT] Mekgineer Thermaplugg") and loot[1].startswith("[LOOT] Mekgineer Thermaplugg"), loot
assert loot[2].startswith("[LOOT] Trash"), loot
assert g.RaidRelayDB.postSound is True and g.RaidRelayDB.syncButton is None
print("SOURCE OK")
