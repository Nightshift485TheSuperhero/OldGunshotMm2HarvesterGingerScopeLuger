local Players = game:GetService("Players")
local SoundService = game:GetService("SoundService")
local ContentProvider = game:GetService("ContentProvider")

local localPlayer = Players.LocalPlayer
local mouse = localPlayer:GetMouse()

-- Your 3 custom kill-shot Sound IDs
local NORMAL_KILL_SOUND_ID = "rbxassetid://135358622908846"      -- mm2-sheriff-hit
local HARVESTER_KILL_SOUND_ID = "rbxassetid://87359591155512"    -- harvester-hit-without-reloading
local GINGERSCOPE_KILL_SOUND_ID = "rbxassetid://18504617587"     -- GingerScope-Hit-Sound-Effect

-- Volume settings (boosted higher; Roblox max is 10)
local NORMAL_VOLUME = 5.5
local HARVESTER_VOLUME = 5.5
local GINGERSCOPE_VOLUME = 6.0

-- Clean up old instances if re-executing
for _, name in ipairs({"MM2_NormalKillSound", "MM2_HarvesterKillSound", "MM2_GingerscopeKillSound"}) do
	if SoundService:FindFirstChild(name) then
		SoundService[name]:Destroy()
	end
end

local function createSound(name, soundId, volume)
	local s = Instance.new("Sound")
	s.Name = name
	s.SoundId = soundId
	s.Volume = volume
	s.Parent = SoundService

	task.spawn(function()
		local ok, objs = pcall(function()
			return game:GetObjects(soundId)
		end)
		if ok and objs and objs then
			local innerSound = objs:IsA("Sound") and objs or objs:FindFirstChildWhichIsA("Sound", true)
			if innerSound and innerSound.SoundId ~= "" then
				s.SoundId = innerSound.SoundId
			end
		end
		pcall(function()
			ContentProvider:PreloadAsync({s})
		end)
	end)

	return s
end

local normalKillSound = createSound("MM2_NormalKillSound", NORMAL_KILL_SOUND_ID, NORMAL_VOLUME)
local harvesterKillSound = createSound("MM2_HarvesterKillSound", HARVESTER_KILL_SOUND_ID, HARVESTER_VOLUME)
local gingerscopeKillSound = createSound("MM2_GingerscopeKillSound", GINGERSCOPE_KILL_SOUND_ID, GINGERSCOPE_VOLUME)

-- State tracking
local lastShotTime = 0
local muteGunshotUntil = 0
local activeGunHandle = nil
local activeGunType = "Normal"
local playedForCurrentShot = false
local originalVolumes = setmetatable({}, {__mode = "k"})

-- Deep scan of Tool + Player equipped weapon data to reliably detect Gingerscope & Harvester
local function detectGunCategory(tool)
	local scanStrings = {}

	local function collectFromInstance(inst)
		if not inst then return end
		table.insert(scanStrings, string.lower(inst.Name))
		for k, v in pairs(inst:GetAttributes()) do
			table.insert(scanStrings, string.lower(tostring(k) .. " " .. tostring(v)))
		end
		for _, desc in ipairs(inst:GetDescendants()) do
			table.insert(scanStrings, string.lower(desc.Name))
			for k, v in pairs(desc:GetAttributes()) do
				table.insert(scanStrings, string.lower(tostring(k) .. " " .. tostring(v)))
			end
			if desc:IsA("StringValue") then
				table.insert(scanStrings, string.lower(desc.Value))
			elseif desc:IsA("Sound") then
				table.insert(scanStrings, string.lower(desc.SoundId))
			elseif desc:IsA("MeshPart") then
				table.insert(scanStrings, string.lower(desc.MeshId .. " " .. desc.TextureID))
			elseif desc:IsA("SpecialMesh") then
				table.insert(scanStrings, string.lower(desc.MeshId .. " " .. desc.TextureId))
			end
		end
	end

	collectFromInstance(tool)

	for _, child in ipairs(localPlayer:GetChildren()) do
		if not child:IsA("Backpack") and not child:IsA("PlayerGui") and not child:IsA("PlayerScripts") then
			collectFromInstance(child)
		end
	end

	local fullText = table.concat(scanStrings, " ")

	if string.find(fullText, "gingerscope")
		or string.find(fullText, "ginger scope")
		or string.find(fullText, "ginger_scope")
		or (tool and tool:FindFirstChild("Scope", true)) then
		return "Gingerscope"
	end

	if string.find(fullText, "harvester")
		or (tool and (tool:FindFirstChild("Bow", true) or tool:FindFirstChild("Crossbow", true))) then
		return "Harvester"
	end

	return "Normal"
end

-- Check if a character/player is the Murderer
local function isMurdererCharacter(model)
	if not model then return false end
	local plr = Players:GetPlayerFromCharacter(model)
	if not plr or plr == localPlayer then return false end

	if model:FindFirstChild("Knife") then
		return true
	end
	local bp = plr:FindFirstChild("Backpack")
	if bp and bp:FindFirstChild("Knife") then
		return true
	end
	local roleVal = plr:FindFirstChild("Role") or plr:FindFirstChild("role")
	if roleVal and roleVal:IsA("StringValue") and string.lower(roleVal.Value) == "murderer" then
		return true
	end
	return false
end

-- Identify ALL gunshot/crossbow/sniper firing sounds while NEVER touching Reload / Equip / Victory sounds
local function isGunshotOnly(snd, gunHandle)
	if not snd or not snd:IsA("Sound") then return false end
	if snd == normalKillSound or snd == harvesterKillSound or snd == gingerscopeKillSound then
		return false
	end

	local n = string.lower(snd.Name)

	-- Strictly protect reload, equip, and round-victory sounds
	if string.find(n, "reload")
		or string.find(n, "cock")
		or string.find(n, "equip")
		or string.find(n, "draw")
		or string.find(n, "win")
		or string.find(n, "victory") then
		return false
	end

	if gunHandle and snd:IsDescendantOf(gunHandle) then
		return true
	end

	local toolParent = snd:FindFirstAncestorOfClass("Tool")
	if toolParent then
		return true
	end

	if string.find(n, "fire")
		or string.find(n, "shoot")
		or string.find(n, "shot")
		or string.find(n, "bang")
		or string.find(n, "gun")
		or string.find(n, "sniper")
		or string.find(n, "scope")
		or string.find(n, "harvester")
		or string.find(n, "crossbow")
		or string.find(n, "bow")
		or string.find(n, "arrow")
		or string.find(n, "bolt")
		or string.find(n, "release") then
		return true
	end

	return false
end

local function silenceGunshot(snd)
	if originalVolumes[snd] == nil and snd.Volume > 0 then
		originalVolumes[snd] = snd.Volume
	end
	snd.Volume = 0
	if snd.IsPlaying then
		snd:Stop()
	end
end

-- Mute ALL old firing sounds (Normal, Harvester, and Gingerscope) while leaving reload & victory audio intact
local function muteAllOldGunshots(gunHandle)
	muteGunshotUntil = os.clock() + 0.9

	if gunHandle then
		for _, desc in ipairs(gunHandle:GetDescendants()) do
			if isGunshotOnly(desc, gunHandle) then
				silenceGunshot(desc)
			end
		end
	end

	for _, desc in ipairs(SoundService:GetDescendants()) do
		if isGunshotOnly(desc, gunHandle) then
			silenceGunshot(desc)
		end
	end

	for _, desc in ipairs(workspace:GetDescendants()) do
		if isGunshotOnly(desc, gunHandle) then
			silenceGunshot(desc)
		end
	end

	task.delay(1.0, function()
		if os.clock() >= muteGunshotUntil then
			for snd, origVol in pairs(originalVolumes) do
				if snd and snd.Parent then
					snd.Volume = origVol
				end
			end
			table.clear(originalVolumes)
		end
	end)
end

-- Play the matching custom audio cleanly via PlayLocalSound
local function triggerKillShotAudio(gunHandle, gunType)
	muteAllOldGunshots(gunHandle)

	local chosenSound = normalKillSound
	if gunType == "Gingerscope" then
		chosenSound = gingerscopeKillSound
	elseif gunType == "Harvester" then
		chosenSound = harvesterKillSound
	end

	if os.clock() - (chosenSound:GetAttribute("LastPlayed") or 0) < 0.8 then
		return
	end
	chosenSound:SetAttribute("LastPlayed", os.clock())

	chosenSound.TimePosition = 0
	SoundService:PlayLocalSound(chosenSound)
end

-- Intercept any gunshot/crossbow/sniper sound that triggers on the exact same frame as your kill shot
local function attachGunshotInterceptor(snd)
	if not snd:IsA("Sound") then return end
	if snd == normalKillSound or snd == harvesterKillSound or snd == gingerscopeKillSound then return end
	if snd:GetAttribute("GunIntercepted") then return end
	snd:SetAttribute("GunIntercepted", true)

	snd.Played:Connect(function()
		if os.clock() <= muteGunshotUntil and isGunshotOnly(snd, activeGunHandle) then
			silenceGunshot(snd)
		end
	end)
end

for _, d in ipairs(SoundService:GetDescendants()) do
	attachGunshotInterceptor(d)
end
SoundService.DescendantAdded:Connect(attachGunshotInterceptor)
workspace.DescendantAdded:Connect(function(d)
	if d:IsA("Sound") then
		attachGunshotInterceptor(d)
		if os.clock() <= muteGunshotUntil and isGunshotOnly(d, activeGunHandle) then
			silenceGunshot(d)
		end
	end
end)

-- Hook any Sheriff Gun tool in Character or Backpack
local function isSheriffTool(tool)
	if not tool or not tool:IsA("Tool") then return false end
	local n = string.lower(tool.Name)
	if n == "gun"
		or string.find(n, "revolver")
		or string.find(n, "luger")
		or string.find(n, "bringer")
		or string.find(n, "harvester")
		or string.find(n, "gingerscope")
		or string.find(n, "scope")
		or string.find(n, "blaster")
		or string.find(n, "laser")
		or string.find(n, "shark") then
		return true
	end
	return false
end

local function hookSheriffGun(tool)
	if not isSheriffTool(tool) then return end
	if tool:GetAttribute("MultiGunHooked") then return end
	tool:SetAttribute("MultiGunHooked", true)

	for _, d in ipairs(tool:GetDescendants()) do
		attachGunshotInterceptor(d)
	end
	tool.DescendantAdded:Connect(attachGunshotInterceptor)

	tool.Activated:Connect(function()
		local char = localPlayer.Character
		local handle = tool:FindFirstChild("Handle")
		if not char or not handle then return end

		lastShotTime = os.clock()
		activeGunHandle = handle
		activeGunType = detectGunCategory(tool)
		playedForCurrentShot = false

		local origin = handle.Position
		local target = mouse.Hit.Position
		local direction = (target - origin).Unit

		local rayParams = RaycastParams.new()
		rayParams.FilterDescendantsInstances = {char, tool}
		rayParams.FilterType = Enum.RaycastFilterType.Exclude

		local hitResult = workspace:Spherecast(origin, 0.6, direction * 500, rayParams)
			or workspace:Raycast(origin, direction * 500, rayParams)

		if hitResult and hitResult.Instance then
			local hitModel = hitResult.Instance:FindFirstAncestorOfClass("Model")
			if isMurdererCharacter(hitModel) then
				playedForCurrentShot = true
				triggerKillShotAudio(handle, activeGunType)
			end
		end
	end)
end local function onCharacterAdded(char)
if not char then return end
for _, item in ipairs(char:GetChildren()) do
hookSheriffGun(item)
end
char.ChildAdded:Connect(hookSheriffGun)
local bp = localPlayer:FindFirstChild("Backpack")
if bp then
for _, item in ipairs(bp:GetChildren()) do
hookSheriffGun(item)
end
bp.ChildAdded:Connect(hookSheriffGun)
end
end
if localPlayer.Character then
onCharacterAdded(localPlayer.Character)
end
localPlayer.CharacterAdded:Connect(onCharacterAdded)
-- Backup confirmation when the Murderer dies right after your shot
local function watchMurdererDeath(plr)
if plr == localPlayer then return end
local function bindChar(char)
local hum = char:WaitForChild("Humanoid", 10)
if not hum then return end
local wasMurd = isMurdererCharacter(char)
local knifeConn = char.ChildAdded:Connect(function(c)
if c.Name == "Knife" then
wasMurd = true
end
end)
hum.Died:Connect(function()
if knifeConn then knifeConn:Disconnect() end
if (wasMurd or isMurdererCharacter(char)) and not playedForCurrentShot and (os.clock() - lastShotTime <= 1.2) then
playedForCurrentShot = true
triggerKillShotAudio(activeGunHandle, activeGunType)
end
end)
end
if plr.Character then
task.spawn(bindChar, plr.Character)
end
plr.CharacterAdded:Connect(bindChar)
end
for _, plr in ipairs(Players:GetPlayers()) do
watchMurdererDeath(plr)
end
Players.PlayerAdded:Connect(watchMurdererDeath)
