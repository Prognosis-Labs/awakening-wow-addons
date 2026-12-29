"""Gargul's off-spec flag: an [OS] line when Gargul announces awards itself, "(OS)" on the line when RaidRelay does."""
src0 = open("rr_master_test.py").read().split('g.fire("ENCOUNTER_END"')[0].replace('lua.execute(src.replace("local', """lua.execute(r'''
Gargul = { Events = { L = {} } }
function Gargul.Events:register(id, event, fn) self.L[event] = fn return true end
function award(link, who, isOS, ago, event)
  Gargul.Events.L[event or "GL.ITEM_AWARDED"](nil, { itemLink = link, awardedTo = who, OS = isOS, timestamp = time() - (ago or 0) })
end
''')
lua.execute(src.replace("local""", 1)
exec(src0)
lines()                                                     # the two-second timer that hooks Gargul
g.RaidRelayDB.sendAwards = False
n = len(lines())
g.award(L(1), "Hubert Smith", True)
g.award(L(2), "Reza Khan", False)                           # main spec: nothing to say
g.award(L(2), "||de||", True)                               # a disenchant
g.award(L(2), "Old One", True, 13 * 3600)                   # an old award synced by someone else
g.fire("CHAT_MSG_RAID", f"{L(1)} was awarded to Hubert Smith. Congrats!")
assert lines()[n:] == [f"[OS] {L(1)} (id 101) -> Hubert Smith"], lines()[n:]
g.award(L(2), "Haar Windfury", True, 0, "GL.ITEM_AWARD_EDITED")
assert lines()[-1] == f"[OS] {L(2)} (id 102) -> Haar Windfury"
g.RaidRelayDB.sendAwards = True
n = len(lines())
g.award(L(1), "Drahlz Furreal", True)
g.fire("CHAT_MSG_RAID", f"{L(1)} was awarded to Drahlz Furreal. Congrats!")
assert lines()[n:] == [f"[AWARD] {L(1)} (id 101) -> Drahlz Furreal (OS) @1800000000"], lines()[n:]
g.RaidRelayDB.sendAwards, g.RaidRelayDB.sendOS = False, False
n = len(lines())
g.award(L(1), "Ni Hoo", True)
assert len(lines()) == n
g.SlashCmdList.RAIDRELAY("")
assert not any("failed to open" in g.chat[i] or "error" in g.chat[i].lower() for i in range(1, len(g.chat) + 1))
print("OFF SPEC OK")
