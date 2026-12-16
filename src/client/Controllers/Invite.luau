--!strict
-- "Invite friends" in the plaza: a big button down the right-hand side, under Shop and
-- Perks, that opens Roblox's own invite window. Roblox decides who can be invited and
-- sends the invites; the game only asks first whether this account may send any (some
-- accounts may not), and says so with a short notice when it can't.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SocialService = game:GetService("SocialService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Palette = require(Shared.Palette)
local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local Sticker = require(script.Parent.Parent.UI.Sticker)
local Audio = require(script.Parent.Audio)
local Plaza = require(script.Parent.Plaza)

local Invite = {}

local UI = Palette.ui
local WIDTH, HEIGHT = 168, 68
-- Shop and Perks sit at 34% down, 40 px either side of it; this goes one step below.
local Y_SCALE, Y_OFFSET = 0.34, 120

local button: Sticker.Button? = nil
local asking = false

function Invite.button(): Sticker.Button?
	return button
end

local function canInvite(player: Player): boolean
	local ok, allowed = pcall(function(): boolean
		return SocialService:CanSendGameInviteAsync(player)
	end)
	return ok and allowed == true
end

-- Opens the invite window, if this account may send invites.
function Invite.open()
	local player = Players.LocalPlayer
	if asking or not player or State.phase() ~= "hub" then
		return
	end
	asking = true
	task.spawn(function()
		if canInvite(player) then
			local options = Instance.new("ExperienceInviteOptions")
			options.PromptMessage = "Cook with me in Order Up!"
			local ok = pcall(function()
				SocialService:PromptGameInvite(player, options)
			end)
			if not ok then
				Plaza.toast("Invites aren't working right now", false)
			end
		else
			Plaza.toast("This account can't send invites", false)
		end
		asking = false
	end)
end

local function refresh()
	if button then
		button.root.Visible = State.phase() == "hub"
	end
end

function Invite.init()
	local root, scale = Sticker.screen(Local.screen("OrderUpInvite", 6), "Invite")
	local made = Sticker.button(root, {
		name = "Invite",
		size = UDim2.fromOffset(WIDTH, HEIGHT),
		position = UDim2.new(1, -16, Y_SCALE, Y_OFFSET),
		anchor = Vector2.new(1, 0.5),
		color = UI.sky,
		radius = 18,
		depth = 6,
		onActivated = Invite.open,
	})
	-- Two chef hats, one behind the other: "you and a friend".
	Sticker.icon(made.face, "chef_hat", {
		name = "Friend",
		size = UDim2.fromOffset(34, 34),
		position = UDim2.new(0, 26, 0.5, -6),
		anchor = Vector2.new(0, 0.5),
		z = 3,
	})
	Sticker.icon(made.face, "chef_hat", {
		name = "Icon",
		size = UDim2.fromOffset(40, 40),
		position = UDim2.new(0, 8, 0.5, 4),
		anchor = Vector2.new(0, 0.5),
		z = 4,
	})
	Sticker.text(made.face, {
		name = "Label",
		text = "Invite",
		size = UDim2.new(1, -70, 1, 0),
		position = UDim2.fromOffset(62, 0),
		textSize = 26,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	button = made

	Local.onViewport(function(viewport)
		Sticker.setFit(root, scale, Sticker.fit(viewport))
	end)
	State.Changed:Connect(function(name)
		if name == "Phase" then
			refresh()
		end
	end)
	refresh()

	-- A cheer once invites go out (the window reports who was picked when it closes).
	local ok = pcall(function()
		SocialService.GameInvitePromptClosed:Connect(
			function(player: Player, recipients: { number })
				if player == Players.LocalPlayer and #recipients > 0 then
					Plaza.toast(if #recipients == 1 then "Invite sent!" else "Invites sent!", true)
					Audio.play("coin", 0.05)
				end
			end
		)
	end)
	if not ok then
		warn("[Invite] invite window events unavailable")
	end
end

return Invite
