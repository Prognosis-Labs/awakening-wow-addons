"""With master loot, the loot master collecting drops is never an award; Gargul's announcement is, himself included.
The Send awards switch stops every award line and leaves the drops."""
import sys
exec(open("rr_gear_test.py").read().split("lua.execute(src.replace")[0])
lua.execute(r'''
function GetLootMethod() return "master", 0, 1 end
function GetItemInfo(link) return "Band", link, 4 end
function UnitExists() return false end
function UnitIsDead() return false end
function GetLootThreshold() return 2 end
function GetNumLootItems() return 2 end
function GetLootSlotLink(i) return "|cffa335ee|Hitem:" .. (100 + i) .. "::::::::60|h[Band " .. i .. "]|h|r" end
function GetLootSlotInfo(i) return 1, "Band " .. i, 1, nil, 4 end
function GetLootSourceInfo(i) return "corpse" end
''')
lua.execute(src.replace("local ADDON = ...", 'local ADDON = "RaidRelay"'))
g = lua.globals()
g.fire("ADDON_LOADED", "RaidRelay")
L = lambda i: f"|cffa335ee|Hitem:{100 + i}::::::::60|h[Band {i}]|h|r"


def lines():
    g.run_timers()
    return [g.sent[i] for i in range(1, len(g.sent) + 1)]


g.fire("ENCOUNTER_END", 1, "Kathris", 1, 20, 1)
g.fire("LOOT_OPENED")
for i in (1, 2):
    g.fire("CHAT_MSG_LOOT", f"You receive loot: {L(i)}.")                    # into the loot master's bags
assert [x.split(" ")[0] for x in lines()] == ["[LOOT]", "[LOOT]"], lines()
g.fire("CHAT_MSG_RAID", f"{L(1)} was awarded to Xel. Congrats!")
g.fire("CHAT_MSG_RAID", f"{L(2)} was awarded to Prognosis for MS. Congrats!")       # a real award to himself still counts
aw = [x for x in lines() if x.startswith("[AWARD]")]
assert len(aw) == 2 and aw[0].endswith("-> Xel") and aw[1].endswith("-> Prognosis (MS)"), aw
g.RaidRelayDB.sendAwards = False
g.fire("CHAT_MSG_RAID", f"{L(1)} was awarded to Faraway. Congrats!")
assert len([x for x in lines() if x.startswith("[AWARD]")]) == 2
g.SlashCmdList.RAIDRELAY("")                                                 # the menu still builds
assert not any("failed to open" in g.chat[i] for i in range(1, len(g.chat) + 1)), [g.chat[i] for i in range(1, len(g.chat) + 1)]
print("MASTER LOOT OK")
