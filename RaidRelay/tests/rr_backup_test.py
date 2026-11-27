"""RaidRelay backup: loot that never showed a roll ('X receives loot') right after a boss kill."""
import sys
exec(open("rr_gear_test.py").read().split("lua.execute(src.replace")[0])
lua.execute(r'''
function GetLootMethod() return "personalloot", nil, nil end
function GetItemInfo(link) if link:find("9449") then return "Manual Crowd Pummeler", link, 3 end return "Junk", link, 1 end
function UnitExists() return false end
function UnitIsDead() return false end
''')
lua.execute(src.replace("local ADDON = ...", 'local ADDON = "RaidRelay"'))
g = lua.globals()
g.fire("ADDON_LOADED", "RaidRelay")
g.fire("CHAT_MSG_LOOT", "Xel receives loot: |cff0070dd|Hitem:9449::::::::60|h[Manual Crowd Pummeler]|h|r.")   # no boss yet: ignored
g.run_timers()
assert not any("Pummeler" in g.sent[i] for i in range(1, len(g.sent) + 1))
g.fire("ENCOUNTER_END", 1, "Crowd Pummeler 9-60", 1, 5, 1)
g.fire("CHAT_MSG_LOOT", "Xel receives loot: |cff0070dd|Hitem:9449::::::::60|h[Manual Crowd Pummeler]|h|r.")
g.fire("CHAT_MSG_LOOT", "Xel receives loot: |cff0070dd|Hitem:9449::::::::60|h[Manual Crowd Pummeler]|h|r.")   # same line twice
g.fire("CHAT_MSG_LOOT", "You receive loot: |cff9d9d9d|Hitem:1::::::::60|h[Junk]|h|r.")                         # grey: ignored
g.run_timers()
sent = [g.sent[i] for i in range(1, len(g.sent) + 1)]
print("\n".join(sent))
assert sum(x.startswith("[LOOT] Crowd Pummeler 9-60") for x in sent) == 1, sent
assert sum(x.startswith("[AWARD]") and x.endswith("-> Xel (looted)") for x in sent) == 1, sent
assert any(x.startswith("encounter end") or "encounter end" in x for x in [g.RaidRelayDB.debugLog[i] for i in range(1, len(g.RaidRelayDB.debugLog) + 1)])
print("BACKUP OK")
