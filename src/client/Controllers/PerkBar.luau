--!strict
-- The local player's equipped perks, during a round: a small icon for each at the top of
-- the screen (beside the tip-streak chip, under the score), and a card that says what
-- they do. Click or tap an icon - or press H, or the pad's View button - to show and hide
-- the card. Nothing here decides anything: the icons follow the `PerksOn` attribute the
-- server publishes on the player (Systems/Buffs), and the server applies the effects.
--
-- For tests and tooling:  PerkBar.view(),  PerkBar.toggle() / PerkBar.setOpen(bool),  and
-- PerkBar._debug().force(bool) to show the icons as a round would, whatever the phase.

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Buffs = require(Shared.Buffs)
local Palette = require(Shared.Palette)

local UI = Palette.ui

local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local BuffsView = require(script.Parent.Parent.UI.BuffsView)
local Sticker = require(script.Parent.Parent.UI.Sticker)
local Audio = require(script.Parent.Audio)

local PerkBar = {}

-- Where the HUD keeps its top-left corner (UI/HudView): a 16 pixel margin, the score
-- card (214 x 92) and under it the streak chip (124 x 40, 100 pixels down). The icons sit
-- to the right of that chip, which keeps them left of the ticket rail (it starts 246
-- pixels in) and far from the clock, the music button and the twist chip on the right.
local MARGIN = 16
local CHIP_RIGHT = MARGIN + 124
local CHIP_DOWN = 100
local ICON = 42
local ICON_GAP = 6
local TOPBAR_FALLBACK = 58 -- (as the HUD has it: the strip Roblox keeps its own buttons in)

export type View = {
	root: Frame,
	scale: UIScale,
	bar: Frame,
	icons: { Sticker.Button },
	card: Frame,
	cardFace: Frame,
	open: boolean,
}

local view: View? = nil
local shown: { string } = {} -- the perks the icons were last drawn for
local inset = 0
local forced = false -- tests and previews: behave as if a round were on

function PerkBar.view(): View?
	return view
end

-- The perks this player has equipped, as the server published them.
local function equipped(): { string }
	local raw = Local.attributes():GetAttribute("PerksOn")
	if typeof(raw) ~= "string" or raw == "" then
		return {}
	end
	local ok, list = pcall(HttpService.JSONDecode, HttpService, raw)
	return if ok then Buffs.clean(list) else {}
end

-- Is a round on? (The countdown counts: it is when a chef checks what they brought.)
local function playing(): boolean
	local phase = State.phase()
	return forced or phase == "countdown" or phase == "playing"
end

function PerkBar.setOpen(open: boolean)
	local bar = view
	if not bar then
		return
	end
	local show = open and playing() and #shown > 0
	if bar.open == show then
		return
	end
	bar.open = show
	bar.card.Visible = show
	if show then
		Sticker.pop(bar.card, 1.06)
		Audio.play("ui_open", 0.04)
	else
		Audio.play("ui_close", 0.04)
	end
end

function PerkBar.toggle()
	local bar = view
	if bar then
		PerkBar.setOpen(not bar.open)
	end
end

local function place()
	local bar = view
	if not bar then
		return
	end
	local top = MARGIN + inset + CHIP_DOWN - 1
	bar.bar.Position = UDim2.fromOffset(CHIP_RIGHT + 8, top)
	bar.card.Position = UDim2.fromOffset(MARGIN, top + ICON + 8)
end

local function refresh()
	local bar = view
	if not bar then
		return
	end
	local now = equipped()
	if table.concat(now, ",") ~= table.concat(shown, ",") then
		shown = now
		for index, button in bar.icons do
			local buff = if now[index] then Buffs.get(now[index]) else nil
			button.root.Visible = buff ~= nil
			if buff then
				local icon = button.icon
				if icon then
					Sticker.setIcon(icon, buff.icon)
				end
				button.setColor(
					(Buffs.rarityColors[buff.rarity] or UI.paperShade):Lerp(UI.white, 0.45)
				)
				button.root:SetAttribute("Perk", buff.id)
			end
		end
		local height = BuffsView.fillCard(bar.cardFace, now)
		bar.card.Size = UDim2.fromOffset(BuffsView.CARD_WIDTH, height + 5)
	end
	local visible = playing() and #shown > 0
	bar.bar.Visible = visible
	if not visible and bar.open then
		bar.open = false
		bar.card.Visible = false
	end
end

function PerkBar.init()
	local gui = Local.screen("OrderUpPerkBar", 6)
	local root, scale = Sticker.screen(gui, "PerkBar")
	local bar = Sticker.frame(root, {
		name = "Icons",
		size = UDim2.fromOffset(Buffs.SLOTS * (ICON + ICON_GAP), ICON),
		visible = false,
	})
	local icons: { Sticker.Button } = {}
	for index = 1, Buffs.SLOTS do
		local button = Sticker.button(bar, {
			name = "Perk" .. index,
			size = UDim2.fromOffset(ICON, ICON),
			position = UDim2.fromOffset((index - 1) * (ICON + ICON_GAP), 0),
			color = UI.paper,
			icon = "sparkle",
			iconSize = 28,
			radius = 13,
			depth = 4,
			visible = false,
			onActivated = PerkBar.toggle,
		})
		-- (the pad has its own way in - the View button - so that walking a chef about
		-- never moves a selection box onto these)
		button.root.Selectable = false
		icons[index] = button
	end

	local card, cardFace = Sticker.card(root, {
		name = "Card",
		size = UDim2.fromOffset(BuffsView.CARD_WIDTH, 100),
		color = UI.paper,
		radius = 16,
		depth = 5,
		z = 4,
		visible = false,
	})
	Sticker.text(cardFace, {
		name = "Title",
		text = "Your perks",
		size = UDim2.new(1, -24, 0, 28),
		position = UDim2.fromOffset(12, 6),
		textSize = 20,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	-- a tap on the card puts it away again
	local shut = Instance.new("TextButton")
	shut.Name = "Shut"
	shut.Text = ""
	shut.AutoButtonColor = false
	shut.Selectable = false
	shut.BackgroundTransparency = 1
	shut.Size = UDim2.fromScale(1, 1)
	shut.ZIndex = 9
	shut.Parent = card
	shut.Activated:Connect(function()
		PerkBar.setOpen(false)
	end)

	view = {
		root = root,
		scale = scale,
		bar = bar,
		icons = icons,
		card = card,
		cardFace = cardFace,
		open = false,
	}

	Local.onViewport(function(viewport)
		local fit = Sticker.fit(viewport)
		Sticker.setFit(root, scale, fit)
		-- the HUD's top-left corner sits below Roblox's own buttons: so do these
		local ok, topbar = pcall(function(): Rect
			return GuiService.TopbarInset
		end)
		local height = if ok and typeof(topbar) == "Rect" then topbar.Height else 0
		inset = (if height > 0 then height else TOPBAR_FALLBACK) / fit
		place()
	end)

	Local.attributes():GetAttributeChangedSignal("PerksOn"):Connect(refresh)
	State.Changed:Connect(function(name)
		if name == "Phase" then
			refresh()
		end
	end)
	refresh()
end

function PerkBar.start()
	if not RunService:IsClient() or Local.isTest() then
		return
	end
	-- H, or the pad's View button: the keys that open the shop window between rounds show
	-- the perks card during one.
	ContextActionService:BindActionAtPriority(
		"OrderUpPerkBar",
		function(_, state: Enum.UserInputState)
			if not playing() or #shown == 0 then
				return Enum.ContextActionResult.Pass
			end
			if state == Enum.UserInputState.Begin then
				PerkBar.toggle()
			end
			return Enum.ContextActionResult.Sink
		end,
		false,
		Enum.ContextActionPriority.High.Value + 2,
		Enum.KeyCode.H,
		Enum.KeyCode.ButtonSelect
	)
end

-- For tests and tooling.
function PerkBar._debug()
	return {
		refresh = refresh,
		-- Shows the icons as a round would (true), or goes back to following the phase.
		force = function(value: boolean)
			forced = value
			refresh()
		end,
		equipped = equipped,
	}
end

return PerkBar
