-- Minimap button. Left-click opens the menu, right-click syncs with the loot bot. Drag it around the
-- minimap's edge. The menu has a checkbox to hide or show it.
local CFG = {
	db = "RaidRelayDB", title = "RaidRelay", icon = "Interface\\Icons\\INV_Misc_Note_01", angle = 200,
	left = function() SlashCmdList.RAIDRELAY("") end,
	right = function() if RaidRelay_Sync then RaidRelay_Sync() end end,
	lines = { "Left-click: open the menu", "Right-click: Sync with the loot bot (send drops, awards, attendance, gear)" },
	-- the menu's "Show minimap button" checkbox calls SlashCmdList.RAIDRELAY("minimap"): toggle it here
	onLogin = function(refresh)
		local original = SlashCmdList["RAIDRELAY"]
		if not original then return end
		SlashCmdList["RAIDRELAY"] = function(msg, ...)
			if (msg or ""):lower():match("^%s*minimap%s*$") then
				RaidRelayDB.minimapHide = not RaidRelayDB.minimapHide
				RaidRelayDB.minimapShow = not RaidRelayDB.minimapHide
				refresh()
			else
				return original(msg, ...)
			end
		end
	end,
}

-- With LibDBIcon loaded (Leatrix Plus and many other addons ship it), the button is a standard LibDBIcon button,
-- so minimap tidiers such as Leatrix Plus show it by its proper name. Without it, a plain button of our own.
local button, icon, ldbName
local function store()
	_G[CFG.db] = _G[CFG.db] or {}
	return _G[CFG.db]
end

local function tooltip(tt)
	tt:AddLine(CFG.title .. (CFG.status and ("  " .. CFG.status()) or ""))
	for _, line in ipairs(CFG.lines) do tt:AddLine(line, 1, 1, 1) end
	tt:AddLine("Drag: move this button", 0.7, 0.7, 0.7)
end

local function click(which)
	if which == "RightButton" and CFG.right then CFG.right() else CFG.left() end
end

local function libDBIcon()
	if not LibStub then return end
	local ldb, dbi = LibStub("LibDataBroker-1.1", true), LibStub("LibDBIcon-1.0", true)
	if not ldb or not dbi then return end
	local s = store()
	s.minimapIcon = s.minimapIcon or { minimapPos = s.minimapAngle or CFG.angle }
	s.minimapIcon.hide = s.minimapHide and true or false
	local obj = ldb:NewDataObject(CFG.title, {
		type = "launcher", label = CFG.title, icon = CFG.icon,
		OnClick = function(_, which) click(which) end,
		OnTooltipShow = function(tt) tooltip(tt) end,
	})
	if not obj then return end
	dbi:Register(CFG.title, obj, s.minimapIcon)
	ldbName = CFG.title
	button = dbi:GetMinimapButton(CFG.title)
	icon = button and button.icon
	return true
end

local function place()
	local a = math.rad(store().minimapAngle or CFG.angle)
	local r = (Minimap:GetWidth() / 2) + 5
	button:ClearAllPoints()
	button:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
end

local function ownButton()
	local b = CreateFrame("Button", CFG.title .. "MinimapButton", Minimap)
	button = b
	b:SetSize(31, 31)
	b:SetFrameStrata("MEDIUM")
	b:SetFrameLevel(8)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b:RegisterForDrag("LeftButton")
	b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	bg:SetSize(20, 20)
	bg:SetPoint("TOPLEFT", 7, -5)
	icon = b:CreateTexture(nil, "ARTWORK")
	icon:SetTexture(CFG.icon)
	icon:SetSize(17, 17)
	icon:SetPoint("TOPLEFT", 7, -6)
	local border = b:CreateTexture(nil, "OVERLAY")
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	border:SetSize(53, 53)
	border:SetPoint("TOPLEFT")
	b:SetScript("OnClick", function(_, which) click(which) end)
	b:SetScript("OnDragStart", function(self)
		self:SetScript("OnUpdate", function()
			local mx, my = Minimap:GetCenter()
			local px, py = GetCursorPosition()
			local scale = Minimap:GetEffectiveScale()
			store().minimapAngle = math.deg(math.atan2(py / scale - my, px / scale - mx))
			place()
		end)
	end)
	b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		tooltip(GameTooltip)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function create()
	if button or not Minimap then return end
	if not libDBIcon() then ownButton() end
end

-- Shows or hides the button (and greys the icon when CFG.dim says so). Called on login and by the addon.
local function refresh()
	create()
	if not button then return end
	local hide = store().minimapHide and true or false
	if ldbName then
		local dbi = LibStub("LibDBIcon-1.0", true)
		store().minimapIcon.hide = hide
		if hide then dbi:Hide(ldbName) else dbi:Show(ldbName) end
	else
		place()
		button:SetShown(not hide)
	end
	if icon and icon.SetDesaturated and CFG.dim then icon:SetDesaturated(CFG.dim() and true or false) end
end
_G[CFG.title .. "MinimapRefresh"] = refresh

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function()
	if CFG.onLogin then CFG.onLogin(refresh) end
	refresh()
end)
