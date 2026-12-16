--!strict
-- Hats, gameplay perks, the daily reward, the group reward and the tutorial, on the
-- client: one window (UI/PerksView, titled "Shop") and the tutorial cards
-- (UI/TutorialView). Nothing is granted here. This controller asks (BuyHat, WearHat,
-- ClaimDaily, VerifyGroup, TutorialDone, Spin, EquipPerk), and shows what the server
-- publishes on the player (Hats, Hat, DailyDay, DailyStreak, Flags, PerksOwned, PerksOn,
-- SpinDay, PaidSpins) and answers through the `Notice` and `Spun` remotes.
--
-- Gameplay perks (Shared/Buffs) are won on the spinner in the window's Perks tab -
-- Perks.open("Perks") - and equipped there; Controllers/PerkBar shows the equipped ones
-- during a round. Where a spin lands is the server's answer: the reel only plays it back.
--
-- For the HUD:  Perks.open(tab?) / Perks.toggle() / Perks.close(),  Perks.hasNews() for
-- a badge (a daily reward is waiting, or the group reward has not been collected), and
-- Perks.NewsChanged, fired whenever that answer may have changed.

local ContextActionService = game:GetService("ContextActionService")
local GroupService = game:GetService("GroupService")
local GuiService = game:GetService("GuiService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Buffs = require(Shared.Buffs)
local Store = require(Shared.Store)
local Catalog = require(Shared.Perks)
local Net = require(Shared.Net)
local Palette = require(Shared.Palette)
local Signal = require(Shared.Util.Signal)

local UI = Palette.ui

local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local BuffsView = require(script.Parent.Parent.UI.BuffsView)
local PerksView = require(script.Parent.Parent.UI.PerksView)
local Sticker = require(script.Parent.Parent.UI.Sticker)
local TutorialView = require(script.Parent.Parent.UI.TutorialView)
local Audio = require(script.Parent.Audio)
local Input = require(script.Parent.Input)
local Shop = require(script.Parent.Shop)

local Perks = {}

-- Fired when Perks.hasNews() may answer differently.
Perks.NewsChanged = Signal.new() :: Signal.Signal<>

-- Test sessions only: the group prompts that would have opened.
Perks.prompted = {} :: { number }

local ANSWER_TIMEOUT = 15 -- seconds before a request with no answer stops showing as pending
local VERIFY_COOLDOWN = 5.5 -- the server checks a chef's group at most once in 5 seconds
local OFFER_DELAY = 2.5 -- seconds a new chef gets to look around before the offer
local DAY = 86400

-- Notices that are good news: shown in green, with a happy sound.
local GOOD: { [string]: boolean } = {
	perk_hat_bought = true,
	perk_hat_worn = true,
	perk_daily = true,
	perk_group_ok = true,
	perk_tutorial = true,
	perk_equip_on = true,
	perk_equip_off = true,
}

local view: PerksView.View? = nil
local cards: TutorialView.View? = nil
local button: Sticker.Button? = nil

local pending: string? = nil -- "hat:<id>" | "daily" | "group" | "spin" | "perk:<id>"
local pendingToken = 0
local groupStatus = ""
local groupGood = false
local verifiedAt = -VERIFY_COOLDOWN
local news = false

local offered = false -- the tutorial offer has been shown this session
local offerQueued = false
local step = 1
local perkButton: Sticker.Button? = nil
local SIDE_WIDTH, SIDE_HEIGHT = 168, 68
local reported = false -- this session has already told the server about the tutorial

-- The side button that opens the shop window (nil until init).
function Perks.button(): Sticker.Button?
	return button
end

-- And the one beside it that opens the window on its Perks page.
function Perks.perkButton(): Sticker.Button?
	return perkButton
end

function Perks.view(): PerksView.View?
	return view
end

function Perks.tutorialView(): TutorialView.View?
	return cards
end

-- What the server publishes --------------------------------------------------------------

local decoded: { [string]: { raw: string, value: any } } = {}

local function json(name: string): any
	local raw = Local.attributes():GetAttribute(name)
	if typeof(raw) ~= "string" or raw == "" then
		return nil
	end
	local cached = decoded[name]
	if cached and cached.raw == raw then
		return cached.value
	end
	local ok, value = pcall(HttpService.JSONDecode, HttpService, raw)
	if not ok then
		return nil
	end
	decoded[name] = { raw = raw, value = value }
	return value
end

local function number(name: string): number
	local value = Local.attributes():GetAttribute(name)
	return if typeof(value) == "number" then value else 0
end

-- Hats this player has bought: hat id -> true.
function Perks.owned(): { [string]: boolean }
	local out: { [string]: boolean } = {}
	local list = json("Hats")
	if typeof(list) == "table" then
		for _, id in list :: { unknown } do
			if typeof(id) == "string" then
				out[id] = true
			end
		end
	end
	return out
end

function Perks.wearing(): string
	local value = Local.attributes():GetAttribute("Hat")
	return if typeof(value) == "string" and value ~= "" then value else Catalog.DEFAULT_HAT
end

-- One-time things this player has done ("tutorial", "tutorial_paid", "group").
function Perks.flags(): { [string]: boolean }
	local out: { [string]: boolean } = {}
	local map = json("Flags")
	if typeof(map) == "table" then
		for name, value in map :: { [unknown]: unknown } do
			if typeof(name) == "string" and value == true then
				out[name] = true
			end
		end
	end
	return out
end

-- Gameplay perks this player has won on the spinner: perk id -> true.
function Perks.perksOwned(): { [string]: boolean }
	local out: { [string]: boolean } = {}
	local list = json("PerksOwned")
	if typeof(list) == "table" then
		for _, id in list :: { unknown } do
			if typeof(id) == "string" then
				out[id] = true
			end
		end
	end
	return out
end

-- The gameplay perks this player has equipped (at most Buffs.SLOTS, catalogue ids only).
function Perks.equipped(): { string }
	return Buffs.clean(json("PerksOn"))
end

-- Does the server let this player buy spins with coins? (Roblox's policy for their
-- account decides; the server asks. Until it has answered, no.)
function Perks.paidSpins(): boolean
	return Local.attributes():GetAttribute("PaidSpins") == true
end

-- Perk spins bought with Robux and not used yet (kept with the boosts, as "spin").
function Perks.boughtSpins(): number
	local count = State.boosts().spin
	return if typeof(count) == "number" then math.max(0, math.floor(count)) else 0
end

-- Has the server published this player's perks, from their stored wallet?
local function ready(): boolean
	return State.walletReady() and typeof(Local.attributes():GetAttribute("Flags")) == "string"
end

-- Which UTC day it is, by the server's clock.
local function today(): number
	return Catalog.dayOf(State.now())
end

-- Is today's daily reward still to be claimed?
function Perks.dailyReady(): boolean
	return ready() and number("DailyDay") < today()
end

-- Is today's free spin of the perk spinner still to be used?
function Perks.freeSpinReady(): boolean
	return ready()
		and typeof(Local.attributes():GetAttribute("SpinDay")) == "number"
		and number("SpinDay") < today()
end

-- Is there something to collect in the window? (For a badge on its button.)
function Perks.hasNews(): boolean
	return ready() and (Perks.dailyReady() or not Perks.flags()[Catalog.FLAG_GROUP])
end

-- The spin pack for Robux, if it is on sale (Store.spinPacks).
local function spinPack(): Store.Product?
	local pack = Store.spinPacks[1]
	return if pack and pack.id > 0 then pack else nil
end

local function spinPrice(): number?
	local pack = spinPack()
	return if pack then Shop.price(pack.id, pack.price) else nil
end

-- Hats that come with a game pass: what each costs in Robux and how many have gone.
local function passHats(): { [string]: { price: number?, sold: number?, soldOut: boolean } }
	local out = {}
	for _, hat in Catalog.hats do
		local key = hat.pass
		local pass = if key then Store.pass(key) else nil
		if key then
			local sold = ReplicatedStorage:GetAttribute("Limited_" .. key)
			local count = if typeof(sold) == "number" then sold else nil
			out[hat.id] = {
				price = if pass and pass.id > 0 then Shop.price(pass.id, pass.price) else nil,
				sold = count,
				soldOut = hat.limited ~= nil and count ~= nil and count >= hat.limited,
			}
		end
	end
	return out
end

local function refresh()
	local window = view
	if window then
		PerksView.update(window, {
			ready = ready(),
			coins = State.coins(),
			owned = Perks.owned(),
			hat = Perks.wearing(),
			today = today(),
			dailyDay = number("DailyDay"),
			dailyStreak = number("DailyStreak"),
			untilTomorrow = DAY - State.now() % DAY,
			flags = Perks.flags(),
			pending = pending,
			groupStatus = groupStatus,
			groupGood = groupGood,
			perksOwned = Perks.perksOwned(),
			perksOn = Perks.equipped(),
			freeSpin = Perks.freeSpinReady(),
			paidSpins = Perks.paidSpins(),
			bought = Perks.boughtSpins(),
			spinPrice = spinPrice(),
			passHats = passHats(),
		})
	end
	local now = Perks.hasNews()
	if now ~= news then
		news = now
		Perks.NewsChanged:Fire()
	end
end

-- The window -----------------------------------------------------------------------------

-- Where there is time for this: the plaza and the kitchen lobby, never a round.
local function idle(): boolean
	local phase = State.phase()
	return phase == "hub" or phase == "lobby"
end

function Perks.isOpen(): boolean
	local window = view
	return window ~= nil and window.open
end

function Perks.close()
	local window = view
	if window and window.open then
		PerksView.setOpen(window, false)
		Audio.play("ui_close", 0.04)
		if RunService:IsClient() then
			GuiService.SelectedObject = nil
		end
	end
end

-- Opens the window, on `tab` ("Hats" | "Perks" | "Daily" | "Group" | "Help") if one is
-- given.
function Perks.open(tab: PerksView.Tab?)
	local window = view
	local deck = cards
	if not window or not idle() or (deck and (deck.open or deck.offered)) then
		return
	end
	refresh()
	if not window.open then
		Audio.play("ui_open", 0.04)
	end
	PerksView.setOpen(window, true, tab)
	if RunService:IsClient() and Input.device() == "gamepad" then
		GuiService.SelectedObject = window.tabs[window.tab].root
	end
end

function Perks.toggle()
	if Perks.isOpen() then
		Perks.close()
	else
		Perks.open(nil)
	end
end

-- Requests -------------------------------------------------------------------------------

local function settle()
	if pending then
		-- a spin that was refused, or never answered: the reel goes back to rest
		local window = view
		if pending == "spin" and window then
			BuffsView.stopSpin(window.buffs)
		end
		pending = nil
		refresh()
	end
end

-- Sends one request and shows it as on its way until it is answered (or times out).
local function ask(what: string, remote: Net.RemoteName, ...: any)
	if pending or not ready() then
		return
	end
	pending = what
	pendingToken += 1
	local token = pendingToken
	Net.fire(remote, ...)
	refresh()
	task.delay(ANSWER_TIMEOUT, function()
		if pendingToken == token then
			settle()
		end
	end)
end

local function buyHat(hatId: string)
	local hat = Catalog.hat(hatId)
	local key = hat and hat.pass
	if key then
		-- a pass hat: Roblox's own purchase window (the server hands the hat over)
		local offer = passHats()[hatId]
		if offer and offer.price and not offer.soldOut and not Perks.owned()[hatId] then
			Shop.offer("pass", key)
		end
		return
	end
	if
		hat
		and Catalog.forCoins(hat)
		and not Perks.owned()[hatId]
		and State.coins() >= hat.price
	then
		ask("hat:" .. hatId, "BuyHat", hatId)
	end
end

local function wearHat(hatId: string)
	local hat = Catalog.hat(hatId)
	if hat and (Catalog.free(hat) or Perks.owned()[hatId]) and Perks.wearing() ~= hatId then
		ask("hat:" .. hatId, "WearHat", hatId)
	end
end

local function claimDaily()
	if Perks.dailyReady() then
		ask("daily", "ClaimDaily")
	end
end

-- Gameplay perks ---------------------------------------------------------------------------

-- Asks for one spin: the free one of the day, or one paid for with coins. The server
-- decides whether it happens and where it lands; the reel turns until it answers.
local function spin(free: boolean)
	local window = view
	if not window or pending or window.buffs.spinning or not ready() then
		return
	end
	-- (a paid spin uses a spin bought with Robux before it spends any coins)
	local kind: boolean | string = free
	if free then
		if not Perks.freeSpinReady() then
			return
		end
	elseif not Perks.paidSpins() then
		return
	elseif Perks.boughtSpins() > 0 then
		kind = "bought"
	elseif State.coins() < Buffs.SPIN_COST then
		return
	end
	ask("spin", "Spin", kind)
	if pending == "spin" then
		BuffsView.startSpin(window.buffs)
		Audio.play("ui_toggle", 0.04)
		refresh()
	end
end

-- The server's answer to a spin: which perk, whether it was owned already (and the coins
-- paid back for that), and whether it was the free spin.
local function onSpun(buffId: unknown, duplicate: unknown, refund: unknown, _free: unknown)
	local window = view
	local buff = if typeof(buffId) == "string" then Buffs.get(buffId :: string) else nil
	if not window or not buff then
		settle()
		return
	end
	local shop: PerksView.View = window
	local again = duplicate == true
	local back = if typeof(refund) == "number" and refund == refund then math.floor(refund) else 0
	local text = if again
		then string.format("Already yours: +%d coins back", back)
		else "New perk! Equip it on the right."
	local toast = if again
		then string.format("%s again  +%d coins", buff.name, back)
		else string.format("You won %s!", buff.name)
	pendingToken += 1 -- (answered: the timeout no longer applies)
	pending = "spin" -- (the buttons stay still until the reel has stopped)
	BuffsView.land(shop.buffs, buff, text, not again, Local.isTest(), function()
		pending = nil
		refresh()
		Audio.play(if again then "coin" else "purchase", 0.03)
		PerksView.showToast(shop, toast, true)
	end)
	refresh()
end

local function equipPerk(buffId: string, on: boolean)
	local buff = Buffs.get(buffId)
	if not buff or not Perks.perksOwned()[buffId] then
		return
	end
	local equipped = Perks.equipped()
	local isOn = table.find(equipped, buffId) ~= nil
	if isOn == on or (on and #equipped >= Buffs.SLOTS) then
		return
	end
	ask("perk:" .. buffId, "EquipPerk", buffId, on)
end

-- Asks the server to check the group. (The server asks Roblox itself: nothing this
-- client could say about its own membership would be believed.)
local function verifyGroup()
	if pending or Perks.flags()[Catalog.FLAG_GROUP] then
		return
	end
	local left = VERIFY_COOLDOWN - (os.clock() - verifiedAt)
	if left > 0 then
		groupStatus = string.format("One moment - try again in %d s", math.ceil(left))
		groupGood = true
		refresh()
		return
	end
	verifiedAt = os.clock()
	groupStatus = ""
	ask("group", "VerifyGroup")
end

-- Opens Roblox's own "join this group" prompt. Whatever it reports is only used to say
-- something helpful: the reward still goes through Verify and the server's own check.
local function joinGroup()
	if Local.isTest() or not RunService:IsClient() then
		table.insert(Perks.prompted, Catalog.GROUP_ID)
		return
	end
	task.spawn(function()
		local ok, status = pcall(function(): any
			return (GroupService :: any):PromptJoinAsync(Catalog.GROUP_ID)
		end)
		local name = if ok and typeof(status) == "EnumItem" then (status :: EnumItem).Name else ""
		if not ok then
			groupStatus = "Couldn't open the prompt - join the group from the game's page"
			groupGood = false
		elseif name == "Joined" or name == "AlreadyMember" then
			groupStatus = "Joined! Press Verify to collect your coins"
			groupGood = true
		elseif name == "JoinRequestPending" then
			groupStatus = "Request sent - press Verify once you have been let in"
			groupGood = true
		else
			return
		end
		refresh()
	end)
end

-- The tutorial ---------------------------------------------------------------------------

local function reward(): number
	return if Perks.flags()[Catalog.FLAG_TUTORIAL_PAID] then 0 else Catalog.TUTORIAL_REWARD
end

local function device(): TutorialView.Device
	local now = Input.device()
	return if now == "gamepad" or now == "touch" then now else "keyboard"
end

local function focus(target: GuiObject?)
	if RunService:IsClient() and not Local.isTest() then
		GuiService.SelectedObject = if target and Input.device() == "gamepad" then target else nil
	end
end

-- Tells the server the offer was answered, so it is not made again: `finished` when the
-- last card was reached (which pays, once), false for a skip.
local function report(finished: boolean)
	local flags = Perks.flags()
	if finished then
		if not flags[Catalog.FLAG_TUTORIAL_PAID] then
			reported = true
			Net.fire("TutorialDone", true)
		end
	elseif not flags[Catalog.FLAG_TUTORIAL] and not reported then
		reported = true
		Net.fire("TutorialDone", false)
	end
end

local function showStep()
	local deck = cards
	if deck then
		TutorialView.showStep(deck, step, device(), reward())
	end
end

-- Opens the tutorial cards at the first one.
function Perks.tutorial()
	local deck = cards
	if not deck then
		return
	end
	Perks.close()
	offered = true
	TutorialView.setOffer(deck, false)
	step = 1
	showStep()
	if not deck.open then
		Audio.play("ui_open", 0.04)
	end
	TutorialView.setOpen(deck, true)
	focus(deck.next.root)
end

-- Puts the offer and the cards away. Leaving early counts as a skip - unless a round
-- starting is what took them away (`quiet`): then nothing was answered, and the offer is
-- made again another day.
local function closeTutorial(finished: boolean, quiet: boolean?)
	local deck = cards
	if not deck or not (deck.offered or deck.open) then
		return
	end
	if not quiet then
		report(finished)
		if not finished then
			Audio.play("ui_close", 0.04)
		end
	end
	TutorialView.setOffer(deck, false)
	TutorialView.setOpen(deck, false)
	focus(nil)
end

local function nextStep()
	if step >= #TutorialView.STEPS then
		closeTutorial(true)
		return
	end
	step += 1
	Audio.play("ui_toggle", 0.04)
	showStep()
end

local function previousStep()
	if step > 1 then
		step -= 1
		Audio.play("ui_toggle", 0.04)
		showStep()
	end
end

-- Offers the tutorial to a chef who has never been offered it: once per session, once
-- their stored wallet is known, and never while a round is being played.
local function maybeOffer()
	local deck = cards
	if offered or offerQueued or not deck or not ready() or not idle() then
		return
	end
	if Perks.flags()[Catalog.FLAG_TUTORIAL] then
		offered = true -- an old hand: nothing to offer, now or later this session
		return
	end
	offerQueued = true
	task.delay(if Local.isTest() then 0 else OFFER_DELAY, function()
		offerQueued = false
		if offered or not ready() or not idle() or Perks.flags()[Catalog.FLAG_TUTORIAL] then
			return
		end
		offered = true
		Perks.close()
		Audio.play("ready", 0.03)
		TutorialView.setOffer(deck, true)
		focus(deck.yes.root)
	end)
end

-- Notices --------------------------------------------------------------------------------

local function onNotice(code: unknown, text: unknown, coins: unknown)
	if typeof(code) ~= "string" or string.sub(code :: string, 1, 5) ~= "perk_" then
		return
	end
	local name = code :: string
	local message = if typeof(text) == "string" and text ~= ""
		then string.sub(text :: string, 1, 80)
		else Catalog.NOTICES[name] or Buffs.NOTICES[name] or ""
	local good = GOOD[name] == true
	local amount = if typeof(coins) == "number" and coins == coins then math.floor(coins) else 0
	if string.sub(name, 1, 11) == "perk_group_" then
		groupStatus = message
		groupGood = good
	end
	settle()
	refresh()
	local window = view
	if window and message ~= "" then
		local shown = if amount > 0
			then string.format("%s  +%d coins", message, amount)
			else message
		PerksView.showToast(window, shown, good)
	end
	if not good then
		Audio.play("wrong", 0.05)
	elseif amount > 0 then
		Audio.play("purchase", 0.03)
	elseif name == "perk_hat_bought" then
		Audio.play("coin", 0.05)
	else
		Audio.play("ui_toggle", 0.04)
	end
end

-- Lifecycle ------------------------------------------------------------------------------

function Perks.init()
	local gui = Local.screen("OrderUpPerks", 13)
	local window = PerksView.build(gui, {
		onClose = Perks.close,
		onBuyHat = buyHat,
		onWearHat = wearHat,
		onClaimDaily = claimDaily,
		onJoinGroup = joinGroup,
		onVerifyGroup = verifyGroup,
		onTutorial = Perks.tutorial,
		onSpin = spin,
		onBuySpins = function()
			-- paid random items: only offered where Roblox allows them (PaidSpins)
			local pack = spinPack()
			if pack and Perks.paidSpins() then
				Shop.offer("product", pack.key)
			end
		end,
		onEquipPerk = equipPerk,
	})
	view = window
	local deck = TutorialView.build(Local.screen("OrderUpTutorial", 14), {
		onYes = Perks.tutorial,
		onNo = function()
			closeTutorial(false)
		end,
		onBack = previousStep,
		onNext = nextStep,
		onClose = function()
			closeTutorial(false)
		end,
	})
	cards = deck

	-- The ways in: two big buttons down the right-hand side, one for the shop (hats, daily
	-- and group rewards, how to play) and one of its own for perks. The shop's carries a
	-- dot when something waits.
	local corner, cornerScale = Sticker.screen(Local.screen("OrderUpPerksButton", 6), "Perks")
	local function sideButton(
		name: string,
		y: number,
		color: Color3,
		icon: string,
		label: string,
		tab: PerksView.Tab
	): Sticker.Button
		local made = Sticker.button(corner, {
			name = name,
			size = UDim2.fromOffset(SIDE_WIDTH, SIDE_HEIGHT),
			position = UDim2.new(1, -16, 0.34, y),
			anchor = Vector2.new(1, 0.5),
			color = color,
			radius = 18,
			depth = 6,
			onActivated = function()
				if window.open and window.tab == tab then
					Perks.close()
				else
					Perks.open(tab)
				end
			end,
		})
		Sticker.icon(made.face, icon, {
			name = "Icon",
			size = UDim2.fromOffset(44, 44),
			position = UDim2.new(0, 12, 0.5, 0),
			anchor = Vector2.new(0, 0.5),
			z = 3,
		})
		Sticker.text(made.face, {
			name = "Label",
			text = label,
			size = UDim2.new(1, -70, 1, 0),
			position = UDim2.fromOffset(62, 0),
			textSize = 26,
			font = Sticker.TITLE,
			xAlign = Enum.TextXAlignment.Left,
			z = 3,
		})
		return made
	end
	local opener = sideButton("Open", -SIDE_HEIGHT / 2 - 6, UI.sun, "chef_hat", "Shop", "Hats")
	local perkOpener =
		sideButton("OpenPerks", SIDE_HEIGHT / 2 + 6, UI.mint, "star_full", "Perks", "Perks")
	perkButton = perkOpener
	local dot = Instance.new("Frame")
	dot.Name = "News"
	dot.Size = UDim2.fromOffset(14, 14)
	dot.Position = UDim2.new(1, -2, 0, 2)
	dot.AnchorPoint = Vector2.new(1, 0)
	dot.BackgroundColor3 = UI.tomato
	dot.BorderSizePixel = 0
	dot.ZIndex = 5
	local round = Instance.new("UICorner")
	round.CornerRadius = UDim.new(1, 0)
	round.Parent = dot
	dot.Parent = opener.root
	button = opener
	local function showOpener()
		opener.root.Visible = idle()
		perkOpener.root.Visible = idle()
		-- (in a kitchen a phone's action buttons own the right-hand side: over to the left)
		local left = Input.device() == "touch" and State.phase() ~= "hub"
		for _, side in { opener, perkOpener } do
			local at = side.root.Position
			side.root.AnchorPoint = Vector2.new(if left then 0 else 1, 0.5)
			side.root.Position =
				UDim2.new(if left then 0 else 1, if left then 16 else -16, at.Y.Scale, at.Y.Offset)
		end
		dot.Visible = Perks.hasNews()
	end
	Perks.NewsChanged:Connect(showOpener)
	State.Changed:Connect(function(name)
		if name == "Phase" then
			showOpener()
		end
	end)
	Input.DeviceChanged:Connect(showOpener)
	showOpener()

	Local.onViewport(function(viewport)
		local fit = Sticker.fit(viewport)
		Sticker.setFit(corner, cornerScale, fit)
		Sticker.setFit(window.root, window.scale, fit)
		Sticker.setFit(deck.root, deck.scale, fit)
	end)

	local attributes = Local.attributes()
	local published = {
		"Hats",
		"Hat",
		"DailyDay",
		"DailyStreak",
		"Flags",
		"PerksOwned",
		"PerksOn",
		"SpinDay",
		"PaidSpins",
	}
	for _, name in published do
		attributes:GetAttributeChangedSignal(name):Connect(function()
			refresh()
			maybeOffer()
		end)
	end
	State.WalletChanged:Connect(function()
		refresh()
		maybeOffer()
	end)
	-- limited hats: the count sold everywhere, as the server last heard it
	for _, hat in Catalog.hats do
		if hat.limited and hat.pass then
			ReplicatedStorage:GetAttributeChangedSignal("Limited_" .. hat.pass):Connect(refresh)
		end
	end
	State.Changed:Connect(function(name)
		if name == "Phase" then
			if not idle() then
				Perks.close()
				closeTutorial(false, true)
			end
			maybeOffer()
		end
	end)
	Input.DeviceChanged:Connect(function()
		if deck.open then
			showStep()
		end
	end)
	Net.on("Notice", onNotice)
	Net.on("Spun", onSpun)
end

function Perks.start()
	refresh()
	maybeOffer()

	-- The countdown to the next day, and the day itself turning over.
	task.spawn(function()
		while true do
			task.wait(if Perks.isOpen() then 5 else 30)
			refresh()
		end
	end)

	if not RunService:IsClient() or Local.isTest() then
		return
	end

	-- H (or the pad's View button) opens and closes the window wherever it can be used;
	-- B closes whatever is open. Inside, the pad moves Roblox's own selection around.
	ContextActionService:BindActionAtPriority(
		"OrderUpPerks",
		function(_, state: Enum.UserInputState)
			local deck = cards
			if not idle() or (deck and (deck.open or deck.offered)) then
				return Enum.ContextActionResult.Pass
			end
			if state == Enum.UserInputState.Begin then
				Perks.toggle()
			end
			return Enum.ContextActionResult.Sink
		end,
		false,
		Enum.ContextActionPriority.High.Value + 1,
		Enum.KeyCode.H,
		Enum.KeyCode.ButtonSelect
	)
	ContextActionService:BindActionAtPriority(
		"OrderUpPerksClose",
		function(_, state: Enum.UserInputState)
			local deck = cards
			local showing = deck ~= nil and (deck.open or deck.offered)
			if not showing and not Perks.isOpen() then
				return Enum.ContextActionResult.Pass
			end
			if state == Enum.UserInputState.Begin then
				if showing then
					closeTutorial(false)
				else
					Perks.close()
				end
			end
			return Enum.ContextActionResult.Sink
		end,
		false,
		Enum.ContextActionPriority.High.Value + 3,
		Enum.KeyCode.ButtonB
	)
	-- The pad's shoulder buttons turn the tutorial's cards.
	ContextActionService:BindActionAtPriority(
		"OrderUpTutorialTurn",
		function(_, state: Enum.UserInputState, input: InputObject)
			local deck = cards
			if not deck or not deck.open then
				return Enum.ContextActionResult.Pass
			end
			if state == Enum.UserInputState.Begin then
				if input.KeyCode == Enum.KeyCode.ButtonL1 then
					previousStep()
				else
					nextStep()
				end
			end
			return Enum.ContextActionResult.Sink
		end,
		false,
		Enum.ContextActionPriority.High.Value + 3,
		Enum.KeyCode.ButtonL1,
		Enum.KeyCode.ButtonR1
	)
end

-- For tests and tooling.
function Perks._debug()
	return {
		refresh = refresh,
		buyHat = buyHat,
		wearHat = wearHat,
		claimDaily = claimDaily,
		verifyGroup = verifyGroup,
		joinGroup = joinGroup,
		spin = spin,
		onSpun = onSpun,
		equipPerk = equipPerk,
		nextStep = nextStep,
		previousStep = previousStep,
		closeTutorial = closeTutorial,
		maybeOffer = maybeOffer,
		onNotice = onNotice,
		step = function(): number
			return step
		end,
		pending = function(): string?
			return pending
		end,
		-- Forgets that the offer was made, as a new session would.
		forgetOffer = function()
			offered = false
			reported = false
		end,
	}
end

return Perks
