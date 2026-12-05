--!strict
-- Sound effects (regions of one sprite file) and the background music.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Assets = require(Shared.Assets)
local Sticker = require(script.Parent.Parent.UI.Sticker)

local Audio = {}

local pool: { Sound } = {}
local loops: { [string]: Sound } = {}
local music: Sound? = nil
local musicOn = true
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

function Audio.musicOn(): boolean
	return musicOn
end

function Audio.setMusic(on: boolean)
	musicOn = on
	local track = music
	if track then
		track.Volume = if on then Assets.musicVolume else 0
	end
end

function Audio.init()
	local created = Instance.new("Folder")
	created.Name = "OrderUpAudio"
	created.Parent = SoundService
	folder = created

	local track = Instance.new("Sound")
	track.Name = "Music"
	track.SoundId = Assets.music
	track.Looped = true
	track.Volume = Assets.musicVolume
	track.Parent = created
	music = track

	Sticker.onClick = function()
		Audio.play("ui_click")
	end
end

function Audio.start()
	local track = music
	if track then
		track:Play()
	end
end

return Audio
