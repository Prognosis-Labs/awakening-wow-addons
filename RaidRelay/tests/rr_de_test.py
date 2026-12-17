"""Gargul's disenchant line in raid chat is passed on, with awards switched off too; its trade line isn't."""
src0 = open("rr_master_test.py").read().split('g.fire("ENCOUNTER_END"')[0]
exec(src0)
G = "{rt3} Gargul : "
g.RaidRelayDB.sendAwards = False
g.fire("LOOT_OPENED")
n = len(lines())
g.fire("CHAT_MSG_RAID_LEADER", f"{G}{L(1)} will be disenchanted by Cassin Forever")
g.fire("CHAT_MSG_RAID_LEADER", f"{G}I gave {L(1)} to Cassin Forever")
new = lines()[n:]
assert new == [f"[DE] {L(1)} (id 101) by Cassin Forever"], new
new_link = "|cnIQ3:|Hitem:278918::::::::60:1482:::::::::|h[Gemcutter's Grips]|h|r"              # how Forever writes links
g.fire("CHAT_MSG_RAID_LEADER", f"{G}{new_link} will be disenchanted by Cassin Forever")
assert lines()[-1] == f"[DE] {new_link} (id 278918) by Cassin Forever"
g.RaidRelayDB.sendDE = False
n = len(lines())
g.fire("CHAT_MSG_RAID_LEADER", f"{G}{L(2)} will be disenchanted by Cassin Forever")
assert len(lines()) == n
g.SlashCmdList.RAIDRELAY("")
assert not any("failed to open" in g.chat[i] or "error" in g.chat[i].lower() for i in range(1, len(g.chat) + 1))
print("DISENCHANT OK")
