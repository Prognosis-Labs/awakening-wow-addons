"""RaidRelay with group loot: drops come from START_LOOT_ROLL, winners from 'won' / 'receives loot' lines."""
import sys
exec(open("rr_gear_test.py").read().split("lua.execute(src.replace")[0])
lua.execute(r'''
function GetLootMethod() return "group", nil, nil end
function GetLootThreshold() return 2 end
rolls = { [7] = { "|cff0070dd|Hitem:16688::::::::60|h[Magister's Robes]|h|r", 3 },
          [8] = { "|cff0070dd|Hitem:22268::::::::60|h[Draconic Infused Emblem]|h|r", 3 } }
function GetLootRollItemLink(id) return rolls[id][1] end
function GetLootRollItemInfo(id) return "tex", "name", 1, rolls[id][2] end
function UnitExists() return false end
function UnitIsDead() return false end
loot = { { "|cff0070dd|Hitem:16688::::::::60|h[Magister's Robes]|h|r", 3, true }, { "|cff1eff00|Hitem:555::::::::60|h[Green]|h|r", 2, false } }
function GetNumLootItems() return #loot end
function GetLootSlotLink(i) return loot[i][1] end
function GetLootSlotInfo(i) return "tex", "n", 1, nil, loot[i][2], loot[i][3] end
function GetLootSourceInfo(i) return "corpse-1" end
''')
lua.execute(src.replace("local ADDON = ...", 'local ADDON = "RaidRelay"'))
g = lua.globals()
g.fire("ADDON_LOADED", "RaidRelay")
g.fire("ENCOUNTER_END", 1, "General Drakkisath", 1, 10, 1)
g.run_timers()
start = len(g.sent)
g.fire("LOOT_OPENED")            # the leader opens the corpse: rolled items are left to START_LOOT_ROLL
g.fire("START_LOOT_ROLL", 7, 60)
g.fire("START_LOOT_ROLL", 8, 60)
g.fire("START_LOOT_ROLL", 8, 60) # same roll again: once only
g.fire("CHAT_MSG_LOOT", "Xel has selected Greed for: |cff0070dd|Hitem:16688::::::::60|h[Magister's Robes]|h|r")
g.fire("CHAT_MSG_LOOT", "You have selected Need for: |cff0070dd|Hitem:22268::::::::60|h[Draconic Infused Emblem]|h|r")
g.fire("CHAT_MSG_LOOT", "Xel won: |cff0070dd|Hitem:16688::::::::60|h[Magister's Robes]|h|r")
g.fire("CHAT_MSG_LOOT", "Xel receives loot: |cff0070dd|Hitem:16688::::::::60|h[Magister's Robes]|h|r.")
g.fire("CHAT_MSG_LOOT", "You won: |cff0070dd|Hitem:22268::::::::60|h[Draconic Infused Emblem]|h|r")
g.run_timers()
new = [g.sent[i] for i in range(start + 1, len(g.sent) + 1)]
print("\n".join(new))
loot_lines = [x for x in new if x.startswith("[LOOT]")]
assert len(loot_lines) == 2 and "General Drakkisath" in loot_lines[0], loot_lines
awards = [x for x in new if x.startswith("[AWARD]")]
assert len(awards) == 2, awards
assert awards[0].endswith("-> Xel (greed roll)") and awards[1].endswith("-> Prognosis (need roll)"), awards
print("ROLL OK")

# RC's Group Loot mode: the leader wins the roll, RC announces the real winner
lua.execute(r'''
rc = { enabled = true, handleLoot = true, isMasterLooter = true }
function LibStub(name, silent) if name == "AceAddon-3.0" then return { GetAddon = function(_, n) return n == "RCLootCouncil" and rc or nil end } end end
rolls[9] = { "|cff0070dd|Hitem:22267::::::::60|h[Spellweaver's Turban]|h|r", 3 }
''')
start = len(g.sent)
g.fire("START_LOOT_ROLL", 9, 60)
g.fire("CHAT_MSG_LOOT", "You won: |cff0070dd|Hitem:22267::::::::60|h[Spellweaver's Turban]|h|r")
g.fire("CHAT_MSG_LOOT", "You receive loot: |cff0070dd|Hitem:22267::::::::60|h[Spellweaver's Turban]|h|r.")
g.fire("CHAT_MSG_RAID", "Xel was awarded with |cff0070dd|Hitem:22267::::::::60|h[Spellweaver's Turban]|h|r for Mainspec/Need!")
g.run_timers()
new = [g.sent[i] for i in range(start + 1, len(g.sent) + 1)]
awards = [x for x in new if x.startswith("[AWARD]")]
assert len(awards) == 1 and awards[0].endswith("-> Xel (Mainspec/Need)"), new
print("RC GROUP LOOT OK")

# Gargul's award announcements (plain, with a reason, with points), and the checkbox that turns them off
lua.execute("rc = nil; LibStub = nil")
start = len(g.sent)
g.fire("CHAT_MSG_RAID", "|cnIQ4:|Hitem:13964::::::::60|h[Witchblade]|h|r was awarded to Xel. Congrats!")
g.fire("CHAT_MSG_RAID_WARNING", "|cff0070dd|Hitem:22267::::::::60|h[Spellweaver's Turban]|h|r was awarded to Big-Realm for MS. Congrats!")
g.fire("CHAT_MSG_PARTY", "|cff0070dd|Hitem:12345::::::::60|h[Mr. Item]|h|r was awarded to Zed for 40 points. Congrats!")
g.fire("CHAT_MSG_RAID", "Xel says the Witchblade was awarded to Xel. Congrats!")       # not a Gargul line
g.run_timers()
new = [g.sent[i] for i in range(start + 1, len(g.sent) + 1)]
awards = [x for x in new if x.startswith("[AWARD]")]
assert len(awards) == 3, new
assert awards[0].endswith("(id 13964) -> Xel"), awards
assert awards[1].endswith("(id 22267) -> Big (MS)"), awards
assert awards[2].endswith("(id 12345) -> Zed (DKP 40 points)"), awards
g.RaidRelayDB.gargulAwards = False
start = len(g.sent)
g.fire("CHAT_MSG_RAID", "|cff0070dd|Hitem:999::::::::60|h[Other]|h|r was awarded to Xel. Congrats!")
g.run_timers()
assert not [g.sent[i] for i in range(start + 1, len(g.sent) + 1) if g.sent[i].startswith("[AWARD]")]
print("GARGUL OK")
