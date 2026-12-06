--!strict
-- Sound effects (regions of one sprite file) and the background music: one tune per kind
-- of place (Shared.Music), each a looped region of one music file, cross-faded when the
-- place changes.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Assets = require(Shared.Assets)
local Music = require(Shared.Music)
local State = require(script.Parent.Parent.State)
local Sticker = require(script.Parent.Parent.UI.Sticker)

local Audio = {}

local pool: { Sound } = {}
local loops: { [string]: Sound } = {}
local musicOn = true
local musicLevel = 0.5 -- the player's music slider, 0 to 1; 1 is as loud as the tunes are mixed

local FADE = 0.8 -- seconds to cross from one tune to the next
local SETTLE = 0.3 -- the place must hold still this long before the tune follows it

-- Two players of the same file, so one tune can fade out under the next.
type Deck = { sound: Sound, tween: Tween? }
local decks: { Deck } = {}
local live = 1 -- the deck carrying the current tune
local playing: string? = nil
local started = false
local whole = false -- the file is one tune, not the sprite: loop all of it
local request = 0
local folder: Instance? = nil

local function newSound(): Sound
	local sound = Instance.new("Sound")
	sound.SoundId = Assets.sfx
	sound.PlaybackRegionsEnabled = true
	sound.RollOffMode = Enum.RollOffMode.Linear
	sound.Parent = folder
	return sound
end

-- One-shot effect. `jitter` varies the pitch a little so repeats do not grate.
function Audio.play(name: string, jitter: number?)
	local clip = Assets.clips[name]
	if not clip or not folder then
		return
	end
	local sound = table.remove(pool) or newSound()
	local speed = 1 + (math.random() - 0.5) * 2 * (jitter or 0.05)
	sound.Looped = false
	sound.PlaybackRegion = NumberRange.new(clip.start, clip.finish)
	sound.Volume = clip.volume
	sound.PlaybackSpeed = speed
	sound:Play()
	task.delay((clip.finish - clip.start) / speed + 0.15, function()
		sound:Stop()
		table.insert(pool, sound)
	end)
end

-- Looping bed (sizzle, boil): on while `count` stations need it, louder with more.
function Audio.loop(name: string, count: number)
	local clip = Assets.clips[name]
	if not clip or not folder then
		return
	end
	local sound = loops[name]
	if count <= 0 then
		if sound and sound.IsPlaying then
			sound:Stop()
		end
		return
	end
	if not sound then
		sound = newSound()
		sound.Name = name
		sound.Looped = true
		sound.PlaybackRegion = NumberRange.new(clip.start, clip.finish)
		sound.LoopRegion = NumberRange.new(clip.start, clip.finish)
		loops[name] = sound
	end
	sound.Volume = clip.volume * math.min(1.5, 0.8 + 0.2 * count)
	if not sound.IsPlaying then
		sound:Play()
	end
end

local function volumeOf(name: string?): number
	if not musicOn then
		return 0
	end
	local track = if name and not whole then Assets.tracks[name] else nil
	return (if track then track.volume else Assets.musicVolume) * musicLevel
end

local function fade(deck: Deck, volume: number, seconds: number, thenStop: boolean)
	local running = deck.tween
	if running then
		running:Cancel()
	end
	local tween = TweenService:Create(
		deck.sound,
		TweenInfo.new(seconds, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
		{ Volume = volume }
	)
	deck.tween = tween
	if thenStop then
		tween.Completed:Once(function(state)
			if state == Enum.PlaybackState.Completed then
				deck.sound:Stop()
			end
		end)
	end
	tween:Play()
end

-- Cross-fades to a tune. With regions enabled a looped sound plays PlaybackRegion and
-- loops over LoopRegion; both are the tune's own stretch of the file.
local function switch(name: string)
	local track = Assets.tracks[name]
	if not track or name == playing or whole then
		return
	end
	playing = name
	local old = decks[live]
	live = if live == 1 then 2 else 1
	local new = decks[live]
	fade(old, 0, FADE, true)
	local running = new.tween
	if running then
		running:Cancel()
	end
	local region = NumberRange.new(track.start, track.finish)
	new.sound:Stop()
	new.sound.PlaybackRegion = region
	new.sound.LoopRegion = region
	new.sound.Volume = 0
	new.sound:Play()
	fade(new, volumeOf(name), FADE, false)
end

local function wanted(): string
	local name = Music.forPlace(State.phase(), State.level().theme)
	return if Assets.tracks[name] then name else Music.DEFAULT
end

local function follow()
	if not started or whole then
		return
	end
	request += 1
	local mine = request
	task.delay(SETTLE, function()
		if mine == request then
			switch(wanted())
		end
	end)
end

-- An older upload of the music is a single tune with no regions: loop the whole file.
local function playWhole()
	whole = true
	playing = nil
	for index, deck in decks do
		local running = deck.tween
		if running then
			running:Cancel()
		end
		deck.sound:Stop()
		deck.sound.PlaybackRegionsEnabled = false
		if index == 1 then
			live = 1
			deck.sound.Volume = volumeOf(nil)
			deck.sound:Play()
		end
	end
end

local function checkLength(sound: Sound)
	if not whole and sound.TimeLength > 0 and sound.TimeLength < Assets.musicLength - 1 then
		playWhole()
	end
end

function Audio.musicOn(): boolean
	return musicOn
end

function Audio.setMusic(on: boolean)
	musicOn = on
	local deck = decks[live]
	if deck and started then
		fade(deck, volumeOf(playing), 0.2, false)
	end
end

-- The music slider: 0 (silent) to 1 (as mixed). Starts at half.
function Audio.musicLevel(): number
	return musicLevel
end

function Audio.setMusicLevel(level: number)
	if level ~= level then
		return
	end
	musicLevel = math.clamp(level, 0, 1)
	local deck = decks[live]
	if deck and started then
		fade(deck, volumeOf(playing), 0.1, false)
	end
end

function Audio.init()
	local created = Instance.new("Folder")
	created.Name = "OrderUpAudio"
	created.Parent = SoundService
	folder = created

	for index = 1, 2 do
		local sound = Instance.new("Sound")
		sound.Name = "Music" .. index
		sound.SoundId = Assets.music
		sound.Looped = true
		sound.PlaybackRegionsEnabled = true
		sound.Volume = 0
		sound.Parent = created
		decks[index] = { sound = sound }
	end
	State.Changed:Connect(function(name)
		if name == "Phase" or name == "LevelId" then
			follow()
		end
	end)

	Sticker.onClick = function()
		Audio.play("ui_click")
	end
end

function Audio.start()
	if Assets.music == "" or started then
		return -- nothing uploaded yet: the game is simply quiet
	end
	started = true
	if next(Assets.tracks) == nil then
		playWhole()
		return
	end
	switch(wanted())
	local sound = decks[1].sound
	if sound.IsLoaded then
		checkLength(sound)
	else
		sound.Loaded:Once(function()
			checkLength(sound)
		end)
	end
end

return Audio
