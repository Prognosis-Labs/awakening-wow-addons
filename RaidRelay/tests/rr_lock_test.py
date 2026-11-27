"""RaidRelay under the encounter chat lockdown and hidden ('secret') links."""
import sys
exec(open("rr_gear_test.py").read().split("lua.execute(src.replace")[0])
lua.execute(r'''
function GetLootMethod() return "group", nil, nil end
function GetLootThreshold() return 2 end
locked = true
Enum = { AddOnRestrictionType = { Combat = 0, Encounter = 1, Map = 4 } }
active = { [0] = false, [1] = false, [4] = true }        -- inside an instance: Map is always on
C_RestrictedActions = { IsAddOnRestrictionActive = function(t) return active[t] or (t == 0 and locked) end }
secret = {}
function issecretvalue(v) return secret[v] or false end
hiddenLink = setmetatable({}, {})          -- stands in for a hidden value
secret[hiddenLink] = true
rolls = { [7] = { hiddenLink, 3 } }
realLink = "|cff0070dd|Hitem:9452::::::::60|h[Hydrocane]|h|r"
function GetLootRollItemLink(id) return rolls[id][1] end
function GetLootRollItemInfo(id) return "tex", "name", 1, rolls[id][2] end
function UnitExists() return false end
function UnitIsDead() return false end
-- timers that run later: keep them until we say so
later = {}
C_Timer.After = function(d, fn) table.insert(later, fn) end
function tick() local now_ = later later = {} for _, fn in ipairs(now_) do fn() end if RaidRelay_Flush then RaidRelay_Flush() end end
''')
lua.execute(src.replace("local ADDON = ...", 'local ADDON = "RaidRelay"'))
g = lua.globals()
g.fire("ADDON_LOADED", "RaidRelay")
g.fire("ENCOUNTER_END", 1, "Grubbis", 1, 5, 1)
g.fire("START_LOOT_ROLL", 7, 60)
for _ in range(3): g.tick()
assert len(g.sent) == 0, [g.sent[i] for i in range(1, len(g.sent)+1)]     # locked: nothing posted, nothing lost
lua.execute('rolls[7][1] = realLink')                                       # link readable again
for _ in range(3): g.tick()
assert len(g.sent) == 0                                                       # still locked
lua.execute('locked = false')
for _ in range(10): g.tick()
sent = [g.sent[i] for i in range(1, len(g.sent) + 1)]
print("\n".join(sent))
assert any(x.startswith("[ROSTER] Grubbis") for x in sent), sent
assert sum(x.startswith("[LOOT] Grubbis") and "Hydrocane" in x for x in sent) == 1, sent
g.fire("CHAT_MSG_LOOT", "Xel won: " + g.realLink)
for _ in range(5): g.tick()
sent = [g.sent[i] for i in range(1, len(g.sent) + 1)]
assert sent[-1].endswith("-> Xel (group loot roll)"), sent[-1]
g.fire("CHAT_MSG_LOOT", g.hiddenLink)                                         # a hidden chat line: ignored, no error
print("LOCK OK")
