-- Awakening Recruiter
-- Finds unguilded players with /who, filtered by class and level, and whispers each one a canned
-- recruiting message for their class. Everything is buttons: left-click the minimap button.
--
-- Forever's client only lets an addon send a /who or a whisper from a click, so each Search click
-- runs the next /who in the sweep, and each Whisper click sends one message. Everyone you message
-- (from this addon or by hand) is remembered and marked, so nobody gets whispered twice.

local ADDON = ...
local VERSION = "1.0.3"

local CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
local CLASS_NAME = {
	WARRIOR = "Warrior", PALADIN = "Paladin", HUNTER = "Hunter", ROGUE = "Rogue", PRIEST = "Priest",
	SHAMAN = "Shaman", MAGE = "Mage", WARLOCK = "Warlock", DRUID = "Druid",
}
local RACES = {
	Horde = { "Orc", "Troll", "Tauren", "Undead" },
	Alliance = { "Human", "Dwarf", "Night Elf", "Gnome" },
}

local INTRO = "Hey {first}! <Awakening> is a Horde raiding guild: 20-man Mon/Tue 8:45 PM ET from Dec 9, plus 10-mans. "
local DEFAULT_MESSAGES = {
	DRUID = INTRO .. "We're looking for a Feral tank and a Boomkin. Interested? Happy to answer questions.",
	HUNTER = INTRO .. "We're looking for a Hunter. Interested? Happy to answer questions.",
	DEFAULT = INTRO .. "Always happy to add strong players. Interested? Happy to answer questions.",
}
local NEED_FIRST = { DRUID = true, HUNTER = true } -- ticked on first use

local WHISPER_COOLDOWN = 3 -- seconds between whispers
local WHO_TIMEOUT = 6      -- seconds to wait for /who results
local WHO_CAP = 50         -- the game returns at most this many /who results
local ROWS = 12
local ROW_H = 22

---------------------------------------------------------------------------
-- Saved data
---------------------------------------------------------------------------
local db
local function DB()
	if not db then
		AwakeningRecruiterDB = type(AwakeningRecruiterDB) == "table" and AwakeningRecruiterDB or {}
		db = AwakeningRecruiterDB
	end
	db.classes = db.classes or {}
	if db.classesSet == nil then
		for c in pairs(NEED_FIRST) do db.classes[c] = true end
		db.classesSet = true
	end
	db.minLevel = db.minLevel or 55
	db.maxLevel = db.maxLevel or 60
	db.messages = db.messages or {}
	db.contacted = db.contacted or {} -- [name] = { t, class, level, replied, via }
	db.skip = db.skip or {}
	if db.hideContacted == nil then db.hideContacted = false end
	db.minimapAngle = db.minimapAngle or 200
	return db
end

local function MessageFor(class)
	local d = DB()
	return d.messages[class] or DEFAULT_MESSAGES[class] or d.messages.DEFAULT or DEFAULT_MESSAGES.DEFAULT
end

local function IsSecret(v) return issecretvalue ~= nil and issecretvalue(v) end

-- "Name-Realm" -> "Name"
local function Short(name) return (name or ""):match("^([^%-]+)") or name end
local function Key(name) return Short(name) end

local function Fill(template, p)
	local full = Short(p.name)
	local first = full:match("^(%S+)") or full
	local out = template:gsub("{first}", first):gsub("{name}", full):gsub("{class}", CLASS_NAME[p.class] or "")
	if #out > 255 then out = out:sub(1, 255) end
	return out
end

local function Ago(t)
	local s = time() - (t or 0)
	if s < 60 then return "just now" end
	if s < 3600 then return math.floor(s / 60) .. "m ago" end
	if s < 86400 then return math.floor(s / 3600) .. "h ago" end
	return math.floor(s / 86400) .. "d ago"
end

---------------------------------------------------------------------------
-- The sweep: a queue of /who searches built from the ticked classes and the level range
---------------------------------------------------------------------------
local queue, queuePos = {}, 0
local results = {}   -- list of players from this sweep, newest search first
local seenInSweep = {}
local pendingWho     -- the search we're waiting on
local status = "Tick classes, set levels, then press Search."
local secretNames = false

local function Faction()
	local f = UnitFactionGroup and UnitFactionGroup("player")
	return (f == "Alliance") and "Alliance" or "Horde"
end

local function BuildQueue()
	local d = DB()
	queue, queuePos = {}, 0
	local lo, hi = math.min(d.minLevel, d.maxLevel), math.max(d.minLevel, d.maxLevel)
	for _, c in ipairs(CLASSES) do
		if d.classes[c] then
			queue[#queue + 1] = { class = c, lo = hi, hi = hi }               -- max level first: most likely raid-ready
			if lo < hi then queue[#queue + 1] = { class = c, lo = lo, hi = hi - 1 } end
		end
	end
end

local function Filter(q)
	local f = string.format('c-"%s" %d-%d', CLASS_NAME[q.class], q.lo, q.hi)
	if q.race then f = f .. string.format(' r-"%s"', q.race) end
	return f
end

local function Label(q)
	local lv = q.lo == q.hi and tostring(q.lo) or (q.lo .. "-" .. q.hi)
	return CLASS_NAME[q.class] .. " " .. lv .. (q.race and (" " .. q.race) or "")
end

local function NextLabel()
	local q = queue[queuePos + 1]
	if not q then return nil end
	return Label(q) .. string.format(" (%d/%d)", queuePos + 1, #queue)
end

local Refresh -- set by the UI

-- Called from the Search button's click (the game requires a click for /who).
local function SearchNext()
	if pendingWho and GetTime() - pendingWho.at < WHO_TIMEOUT then
		status = "Still waiting for the last search..."
		Refresh()
		return
	end
	if #queue == 0 or queuePos >= #queue then
		BuildQueue()
		results, seenInSweep = {}, {}
		if #queue == 0 then
			status = "Tick at least one class first."
			Refresh()
			return
		end
	end
	queuePos = queuePos + 1
	local q = queue[queuePos]
	pendingWho = { q = q, at = GetTime() }
	if FriendsFrame then FriendsFrame:UnregisterEvent("WHO_LIST_UPDATE") end -- keep the Who window shut
	if C_FriendList.SetWhoToUi then C_FriendList.SetWhoToUi(true) end
	C_FriendList.SendWho(Filter(q))
	status = "Searching " .. Label(q) .. "..."
	Refresh()
end

local function RestoreFriendsFrame()
	if FriendsFrame then FriendsFrame:RegisterEvent("WHO_LIST_UPDATE") end
end

local function OnWhoResults()
	local p = pendingWho
	pendingWho = nil
	RestoreFriendsFrame()
	if not p then return end
	local q = p.q
	local n = C_FriendList.GetNumWhoResults() or 0
	local found, guilded = 0, 0
	local me = UnitName("player")
	for i = 1, n do
		local w = C_FriendList.GetWhoInfo(i)
		if w then
			if IsSecret(w.fullName) or IsSecret(w.fullGuildName) then
				secretNames = true
			else
				local name = w.fullName
				local guild = w.fullGuildName or ""
				if guild ~= "" then
					guilded = guilded + 1
				elseif name and name ~= me and not seenInSweep[Key(name)] then
					seenInSweep[Key(name)] = true
					table.insert(results, 1, {
						name = name, level = w.level, class = w.filename or q.class,
						race = w.raceStr, zone = w.area, found = time(),
					})
					found = found + 1
				end
			end
		end
	end
	-- Hit the cap? Split this search by race so nobody is missed.
	if n >= WHO_CAP and not q.race then
		local at = queuePos
		for i, race in ipairs(RACES[Faction()]) do
			table.insert(queue, at + i, { class = q.class, lo = q.lo, hi = q.hi, race = race })
		end
		status = string.format("%s: %d without a guild. Hit the %d-player limit, so it'll split by race next.", Label(q), found, WHO_CAP)
	elseif secretNames and found == 0 and n > 0 then
		status = "The game hid the names in /who from addons, so this can't filter them. Sorry!"
	else
		status = string.format("%s: %d without a guild (%d in guilds).", Label(q), found, guilded)
	end
	if queuePos >= #queue then status = status .. " Sweep done; Search starts a new one." end
	Refresh()
end

---------------------------------------------------------------------------
-- Whisper, invite, skip
---------------------------------------------------------------------------
local lastWhisper = 0

local function Contacted(name) return DB().contacted[Key(name)] end

local function Remember(name, class, level, via)
	local d = DB()
	local k = Key(name)
	local c = d.contacted[k] or {}
	c.t = time()
	c.class = c.class or class
	c.level = c.level or level
	c.via = c.via or via
	d.contacted[k] = c
end

local function Whisper(p)
	local left = WHISPER_COOLDOWN - (GetTime() - lastWhisper)
	if left > 0 then
		status = string.format("Wait %.0f more second(s) between whispers.", math.ceil(left))
		Refresh()
		return
	end
	lastWhisper = GetTime()
	C_Timer.After(WHISPER_COOLDOWN + 0.1, function() Refresh() end) -- turn the buttons back on when the wait is over
	SendChatMessage(Fill(MessageFor(p.class), p), "WHISPER", nil, p.name)
	Remember(p.name, p.class, p.level, "addon")
	status = "Whispered " .. Short(p.name) .. "."
	Refresh()
end

-- For people you messaged somewhere else (Discord, before you had the addon): mark or unmark by hand.
local function ToggleMarked(p)
	local d, k = DB(), Key(p.name)
	if d.contacted[k] then
		d.contacted[k] = nil
		status = Short(p.name) .. " is no longer marked as messaged."
	else
		Remember(p.name, p.class, p.level, "marked")
		status = Short(p.name) .. " marked as messaged."
	end
	Refresh()
end

local function CanInvite() return (CanGuildInvite and CanGuildInvite()) and true or false end

local function Invite(p)
	if C_GuildInfo and C_GuildInfo.Invite then C_GuildInfo.Invite(p.name) elseif GuildInvite then GuildInvite(p.name) end
	local c = DB().contacted[Key(p.name)]
	if c then c.invited = time() end
	status = "Sent a guild invite to " .. Short(p.name) .. "."
	Refresh()
end

local function Skip(p)
	DB().skip[Key(p.name)] = true
	status = Short(p.name) .. " hidden. They won't show up again."
	Refresh()
end

local function Visible()
	local d, out = DB(), {}
	for _, p in ipairs(results) do
		local k = Key(p.name)
		if not d.skip[k] and not (d.hideContacted and d.contacted[k]) then out[#out + 1] = p end
	end
	return out
end

---------------------------------------------------------------------------
-- UI
---------------------------------------------------------------------------
local frame, views, rowsUI, logRows = nil, {}, {}, {}
local currentView = "search"
local msgClass = "DRUID"

local function ClassColor(class)
	local c = RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
	return c and c.colorStr and ("|c" .. c.colorStr) or "|cffffffff"
end

local function Button(parent, text, w, h)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(w or 80, h or 22)
	b:SetText(text)
	return b
end

local function Check(parent, label)
	local c = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
	c:SetSize(24, 24)
	c.label = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	c.label:SetPoint("LEFT", c, "RIGHT", 0, 1)
	c.label:SetText(label)
	return c
end

local function NumberBox(parent, w)
	local e = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
	e:SetSize(w or 30, 20)
	e:SetAutoFocus(false)
	e:SetNumeric(true)
	e:SetMaxLetters(2)
	return e
end

local function ShowView(name)
	currentView = name
	for k, v in pairs(views) do v:SetShown(k == name) end
	for _, t in ipairs(frame.tabs) do
		if t.view == name then t:LockHighlight() else t:UnlockHighlight() end
	end
	Refresh()
end

local function BuildSearchView(v)
	local d = DB()
	local title = v:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", 0, 0)
	title:SetText("Classes to look for")
	v.checks = {}
	for i, c in ipairs(CLASSES) do
		local cb = Check(v, ClassColor(c) .. CLASS_NAME[c] .. "|r")
		local col, row = (i - 1) % 5, math.floor((i - 1) / 5)
		cb:SetPoint("TOPLEFT", col * 112, -16 - row * 24)
		cb:SetScript("OnClick", function(self)
			DB().classes[c] = self:GetChecked() and true or nil
			queue, queuePos = {}, 0 -- a changed filter starts a new sweep
			Refresh()
		end)
		v.checks[c] = cb
	end

	local lvl = v:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	lvl:SetPoint("TOPLEFT", 4, -74)
	lvl:SetText("Levels")
	v.minBox = NumberBox(v)
	v.minBox:SetPoint("LEFT", lvl, "RIGHT", 10, 0)
	local to = v:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	to:SetPoint("LEFT", v.minBox, "RIGHT", 4, 0)
	to:SetText("to")
	v.maxBox = NumberBox(v)
	v.maxBox:SetPoint("LEFT", to, "RIGHT", 8, 0)
	local function saveLevels()
		local lo, hi = tonumber(v.minBox:GetText()), tonumber(v.maxBox:GetText())
		if lo then DB().minLevel = math.max(1, math.min(60, lo)) end
		if hi then DB().maxLevel = math.max(1, math.min(60, hi)) end
		queue, queuePos = {}, 0
		Refresh()
	end
	v.minBox:SetScript("OnEditFocusLost", saveLevels)
	v.maxBox:SetScript("OnEditFocusLost", saveLevels)
	v.minBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	v.maxBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)

	v.hide = Check(v, "Hide people I've already messaged")
	v.hide:SetPoint("LEFT", v.maxBox, "RIGHT", 24, 0)
	v.hide:SetScript("OnClick", function(self) DB().hideContacted = self:GetChecked() and true or false; Refresh() end)

	v.search = Button(v, "Search", 260, 26)
	v.search:SetPoint("TOPLEFT", 0, -98)
	v.search:SetScript("OnClick", SearchNext)
	v.restart = Button(v, "New sweep", 90, 26)
	v.restart:SetPoint("LEFT", v.search, "RIGHT", 6, 0)
	v.restart:SetScript("OnClick", function()
		queue, queuePos, results, seenInSweep, pendingWho = {}, 0, {}, {}, nil
		RestoreFriendsFrame()
		status = "Cleared. Press Search to start a new sweep."
		Refresh()
	end)

	v.status = v:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	v.status:SetPoint("TOPLEFT", 0, -130)
	v.status:SetWidth(600)
	v.status:SetJustifyH("LEFT")

	-- header
	local function hdr(text, x)
		local f = v:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		f:SetPoint("TOPLEFT", x, -152)
		f:SetText(text)
	end
	hdr("Name", 4); hdr("Lvl", 142); hdr("Zone", 170); hdr("Messaged", 284)

	v.scroll = CreateFrame("ScrollFrame", "AwakeningRecruiterScroll", v, "FauxScrollFrameTemplate")
	v.scroll:SetPoint("TOPLEFT", 0, -166)
	v.scroll:SetSize(600, ROWS * ROW_H)
	v.scroll:SetScript("OnVerticalScroll", function(self, offset)
		FauxScrollFrame_OnVerticalScroll(self, offset, ROW_H, Refresh)
	end)
	for i = 1, ROWS do
		local r = CreateFrame("Frame", nil, v)
		r:SetSize(600, ROW_H)
		r:SetPoint("TOPLEFT", 0, -166 - (i - 1) * ROW_H)
		local bg = r:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints()
		bg:SetColorTexture(1, 1, 1, i % 2 == 0 and 0.04 or 0)
		r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		r.name:SetPoint("LEFT", 4, 0); r.name:SetWidth(144); r.name:SetJustifyH("LEFT")
		r.level = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		r.level:SetPoint("LEFT", 142, 0)
		r.zone = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		r.zone:SetPoint("LEFT", 170, 0); r.zone:SetWidth(110); r.zone:SetJustifyH("LEFT")
		r.state = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		r.state:SetPoint("LEFT", 284, 0); r.state:SetWidth(90); r.state:SetJustifyH("LEFT")
		r.whisper = Button(r, "Whisper", 58, 20); r.whisper:SetPoint("LEFT", 376, 0)
		r.mark = Button(r, "Mark", 52, 20); r.mark:SetPoint("LEFT", r.whisper, "RIGHT", 2, 0)
		r.invite = Button(r, "Invite", 50, 20); r.invite:SetPoint("LEFT", r.mark, "RIGHT", 2, 0)
		r.skip = Button(r, "Hide", 44, 20); r.skip:SetPoint("LEFT", r.invite, "RIGHT", 2, 0)
		r.whisper:SetScript("OnClick", function() if r.p then Whisper(r.p) end end)
		r.mark:SetScript("OnClick", function() if r.p then ToggleMarked(r.p) end end)
		r.mark:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText(r.p and Contacted(r.p.name) and "Unmark: forget that you messaged them" or "Mark as messaged, for people you messaged outside the addon", 1, 1, 1, true)
			GameTooltip:Show()
		end)
		r.mark:SetScript("OnLeave", function() GameTooltip:Hide() end)
		r.invite:SetScript("OnClick", function() if r.p then Invite(r.p) end end)
		r.skip:SetScript("OnClick", function() if r.p then Skip(r.p) end end)
		r.whisper:SetScript("OnEnter", function(self)
			if not r.p then return end
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText("Sends:", 1, 0.82, 0)
			GameTooltip:AddLine(Fill(MessageFor(r.p.class), r.p), 1, 1, 1, true)
			GameTooltip:Show()
		end)
		r.whisper:SetScript("OnLeave", function() GameTooltip:Hide() end)
		rowsUI[i] = r
	end
end

local function BuildMessagesView(v)
	local t = v:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	t:SetPoint("TOPLEFT", 0, 0)
	t:SetText("The message each class gets. {first} = first name, {name} = full name, {class} = class. Max 255 characters.")
	v.classButtons = {}
	local list = { "DEFAULT" }
	for _, c in ipairs(CLASSES) do list[#list + 1] = c end
	for i, c in ipairs(list) do
		local b = Button(v, c == "DEFAULT" and "Everyone else" or CLASS_NAME[c], 110, 22)
		b:SetPoint("TOPLEFT", 0, -22 - (i - 1) * 24)
		b:SetScript("OnClick", function() msgClass = c; Refresh() end)
		v.classButtons[c] = b
	end
	local box = CreateFrame("Frame", nil, v, BackdropTemplateMixin and "BackdropTemplate" or nil)
	box:SetPoint("TOPLEFT", 122, -22)
	box:SetSize(470, 150)
	if box.SetBackdrop then
		box:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = true, tileSize = 16, edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
		box:SetBackdropColor(0, 0, 0, 0.6)
	end
	local edit = CreateFrame("EditBox", nil, box)
	edit:SetMultiLine(true)
	edit:SetAutoFocus(false)
	edit:SetFontObject(ChatFontNormal)
	edit:SetMaxLetters(255)
	edit:SetPoint("TOPLEFT", 8, -8)
	edit:SetPoint("BOTTOMRIGHT", -8, 8)
	edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	edit:SetScript("OnTextChanged", function(self, user)
		if not user then return end
		local text = self:GetText()
		DB().messages[msgClass] = (text ~= "" and text ~= DEFAULT_MESSAGES[msgClass]) and text or nil
		v.count:SetText(#text .. "/255")
	end)
	box:SetScript("OnMouseDown", function() edit:SetFocus() end)
	v.edit = edit
	v.count = v:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	v.count:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", 0, -4)
	v.which = v:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	v.which:SetPoint("BOTTOMLEFT", box, "TOPLEFT", 0, 4)
	local reset = Button(v, "Back to the default", 150, 22)
	reset:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, -6)
	reset:SetScript("OnClick", function() DB().messages[msgClass] = nil; Refresh() end)
	v.preview = v:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	v.preview:SetPoint("TOPLEFT", reset, "BOTTOMLEFT", 0, -10)
	v.preview:SetWidth(470)
	v.preview:SetJustifyH("LEFT")
end

local function BuildLogView(v)
	local t = v:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	t:SetPoint("TOPLEFT", 0, 0)
	t:SetText("Everyone you've messaged, newest first. Whispers you type yourself count too.")
	v.summary = v:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	v.summary:SetPoint("TOPLEFT", 0, -18)
	v.scroll = CreateFrame("ScrollFrame", "AwakeningRecruiterLogScroll", v, "FauxScrollFrameTemplate")
	v.scroll:SetPoint("TOPLEFT", 0, -38)
	v.scroll:SetSize(600, 15 * ROW_H)
	v.scroll:SetScript("OnVerticalScroll", function(self, offset)
		FauxScrollFrame_OnVerticalScroll(self, offset, ROW_H, Refresh)
	end)
	for i = 1, 15 do
		local r = CreateFrame("Frame", nil, v)
		r:SetSize(600, ROW_H)
		r:SetPoint("TOPLEFT", 0, -38 - (i - 1) * ROW_H)
		r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		r.text:SetPoint("LEFT", 4, 0); r.text:SetWidth(470); r.text:SetJustifyH("LEFT")
		r.forget = Button(r, "Forget", 60, 20)
		r.forget:SetPoint("LEFT", 500, 0)
		r.forget:SetScript("OnClick", function() if r.k then DB().contacted[r.k] = nil; Refresh() end end)
		logRows[i] = r
	end
end

local function RefreshSearch(v)
	local d = DB()
	for c, cb in pairs(v.checks) do cb:SetChecked(d.classes[c] and true or false) end
	if not v.minBox:HasFocus() then v.minBox:SetText(tostring(d.minLevel)) end
	if not v.maxBox:HasFocus() then v.maxBox:SetText(tostring(d.maxLevel)) end
	v.hide:SetChecked(d.hideContacted)
	local nxt = NextLabel()
	v.search:SetText(nxt and ("Search: " .. nxt) or "Search (starts a new sweep)")
	v.status:SetText(status)
	local list = Visible()
	FauxScrollFrame_Update(v.scroll, #list, ROWS, ROW_H)
	local offset = FauxScrollFrame_GetOffset(v.scroll)
	local cooling = GetTime() - lastWhisper < WHISPER_COOLDOWN
	local canInvite = CanInvite()
	for i = 1, ROWS do
		local r, p = rowsUI[i], list[offset + i]
		r.p = p
		if p then
			local c = Contacted(p.name)
			r.name:SetText(ClassColor(p.class) .. Short(p.name) .. "|r")
			r.level:SetText(p.level or "")
			r.zone:SetText(p.zone or "")
			if c then
				local txt = (c.replied and "|cff66ff66replied|r" or "|cffffd200yes|r") .. " " .. Ago(c.t)
				if c.invited then txt = txt .. ", invited" end
				r.state:SetText(txt)
			else
				r.state:SetText("|cff808080no|r")
			end
			r.whisper:SetText(c and "Again" or "Whisper")
			r.mark:SetText(c and "Unmark" or "Mark")
			r.whisper:SetEnabled(not cooling)
			r.invite:SetEnabled(canInvite)
			r:Show()
		else
			r:Hide()
		end
	end
end

local function RefreshMessages(v)
	for c, b in pairs(v.classButtons) do
		if c == msgClass then b:LockHighlight() else b:UnlockHighlight() end
	end
	local text = DB().messages[msgClass] or DEFAULT_MESSAGES[msgClass] or MessageFor(msgClass)
	if not v.edit:HasFocus() then v.edit:SetText(text) end
	v.count:SetText(#v.edit:GetText() .. "/255")
	v.which:SetText(msgClass == "DEFAULT" and "Everyone else" or (ClassColor(msgClass) .. CLASS_NAME[msgClass] .. "|r"))
	v.preview:SetText("Preview: " .. Fill(v.edit:GetText(), { name = "Thrall Saurfang", class = msgClass }))
end

local function RefreshLog(v)
	local d, list, replied = DB(), {}, 0
	for k, c in pairs(d.contacted) do
		list[#list + 1] = { k = k, c = c }
		if c.replied then replied = replied + 1 end
	end
	table.sort(list, function(a, b) return (a.c.t or 0) > (b.c.t or 0) end)
	v.summary:SetText(string.format("%d messaged, %d replied.", #list, replied))
	FauxScrollFrame_Update(v.scroll, #list, 15, ROW_H)
	local offset = FauxScrollFrame_GetOffset(v.scroll)
	for i = 1, 15 do
		local r, e = logRows[i], list[offset + i]
		if e then
			r.k = e.k
			local c = e.c
			r.text:SetText(string.format("%s%s|r  %s  %s %s%s%s", ClassColor(c.class), e.k,
				c.level and ("lvl " .. c.level) or "", c.via == "marked" and "marked" or "messaged", Ago(c.t),
				c.replied and "  |cff66ff66replied|r" or "", c.invited and "  invited" or ""))
			r:Show()
		else
			r.k = nil
			r:Hide()
		end
	end
end

Refresh = function()
	if not frame or not frame:IsShown() then return end
	if currentView == "search" then RefreshSearch(views.search)
	elseif currentView == "messages" then RefreshMessages(views.messages)
	else RefreshLog(views.log) end
end

local function BuildFrame()
	if frame then return end
	frame = CreateFrame("Frame", "AwakeningRecruiterFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	frame:SetSize(640, 470)
	frame:SetPoint("CENTER")
	frame:SetFrameStrata("HIGH")
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:SetMovable(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	if frame.SetBackdrop then
		frame:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
			tile = true, tileSize = 32, edgeSize = 24, insets = { left = 6, right = 6, top = 6, bottom = 6 } })
	end
	tinsert(UISpecialFrames, "AwakeningRecruiterFrame") -- Escape closes it
	local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOP", 0, -14)
	title:SetText("Awakening Recruiter")
	local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -4, -4)

	frame.tabs = {}
	for i, t in ipairs({ { "search", "Find players" }, { "messages", "Messages" }, { "log", "Messaged" } }) do
		local b = Button(frame, t[2], 110, 22)
		b:SetPoint("TOPLEFT", 16 + (i - 1) * 114, -36)
		b.view = t[1]
		b:SetScript("OnClick", function() ShowView(t[1]) end)
		frame.tabs[i] = b
	end
	for _, name in ipairs({ "search", "messages", "log" }) do
		local v = CreateFrame("Frame", nil, frame)
		v:SetPoint("TOPLEFT", 20, -66)
		v:SetPoint("BOTTOMRIGHT", -20, 14)
		views[name] = v
	end
	BuildSearchView(views.search)
	BuildMessagesView(views.messages)
	BuildLogView(views.log)
	frame:SetScript("OnShow", function() Refresh() end)
	frame:Hide()
	ShowView("search")
end

local function Toggle()
	BuildFrame()
	frame:SetShown(not frame:IsShown())
	if frame:IsShown() then Refresh() end
end
AwakeningRecruiter_Toggle = Toggle

---------------------------------------------------------------------------
-- Minimap button (left-click opens the window, drag to move)
---------------------------------------------------------------------------
local mmButton
local function PlaceButton()
	local a = math.rad(DB().minimapAngle)
	local r = (Minimap:GetWidth() / 2) + 5
	mmButton:ClearAllPoints()
	mmButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
end

local function MakeMinimapButton()
	if mmButton or not Minimap then return end
	local b = CreateFrame("Button", "AwakeningRecruiterMinimapButton", Minimap)
	mmButton = b
	b:SetSize(31, 31)
	b:SetFrameStrata("MEDIUM")
	b:SetFrameLevel(8)
	b:RegisterForClicks("LeftButtonUp")
	b:RegisterForDrag("LeftButton")
	b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	bg:SetSize(20, 20)
	bg:SetPoint("TOPLEFT", 7, -5)
	local icon = b:CreateTexture(nil, "ARTWORK")
	icon:SetTexture("Interface\\Icons\\INV_Misc_GroupNeedMore")
	icon:SetSize(17, 17)
	icon:SetPoint("TOPLEFT", 7, -6)
	local border = b:CreateTexture(nil, "OVERLAY")
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	border:SetSize(53, 53)
	border:SetPoint("TOPLEFT")
	b:SetScript("OnClick", Toggle)
	b:SetScript("OnDragStart", function(self)
		self:SetScript("OnUpdate", function()
			local mx, my = Minimap:GetCenter()
			local px, py = GetCursorPosition()
			local scale = Minimap:GetEffectiveScale()
			DB().minimapAngle = math.deg(math.atan2(py / scale - my, px / scale - mx))
			PlaceButton()
		end)
	end)
	b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText("Awakening Recruiter")
		GameTooltip:AddLine("Click to find unguilded players and whisper them.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	PlaceButton()
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("WHO_LIST_UPDATE")
events:RegisterEvent("CHAT_MSG_WHISPER")
events:RegisterEvent("CHAT_MSG_WHISPER_INFORM")
events:SetScript("OnEvent", function(_, event, a1, a2)
	if event == "ADDON_LOADED" then
		if a1 == ADDON then DB(); DB().version = VERSION end
	elseif event == "PLAYER_LOGIN" then
		MakeMinimapButton()
	elseif event == "WHO_LIST_UPDATE" then
		if pendingWho then OnWhoResults() end
	elseif event == "CHAT_MSG_WHISPER_INFORM" then
		-- a whisper you sent, from the addon or typed yourself: mark them as messaged
		if IsSecret(a2) then return end
		Remember(a2, nil, nil, "typed")
		Refresh()
	elseif event == "CHAT_MSG_WHISPER" then
		if IsSecret(a2) then return end
		local c = DB().contacted[Key(a2)]
		if c and not c.replied then
			c.replied = time()
			Refresh()
		end
	end
end)

-- Give up on a /who that never answered so the Who window works normally again.
C_Timer.NewTicker(1, function()
	if pendingWho and GetTime() - pendingWho.at > WHO_TIMEOUT then
		pendingWho = nil
		RestoreFriendsFrame()
		status = "No answer from that search (the game limits how often /who works). Press Search again."
		Refresh()
	end
end)

-- For tests
AwakeningRecruiter_Test = {
	BuildQueue = BuildQueue, Filter = Filter, Fill = Fill, Visible = Visible, SearchNext = SearchNext,
	OnWhoResults = OnWhoResults, Whisper = Whisper, ToggleMarked = ToggleMarked, results = function() return results end,
	queue = function() return queue, queuePos end, status = function() return status end, DB = DB,
}
