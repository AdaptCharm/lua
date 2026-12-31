-- Merge.io — Standalone Merged Script (v3.0 — Value-Optimized Pathfinder)
-- Replaces Skyline Network Loader + Loader Core + Merge.io.lua
-- Load via: loadstring(game:HttpGet("https://raw.githubusercontent.com/AdaptCharm/lua/main/Merge.io.lua?t=" .. os.time()))()

local CONFIG = {
	GAME_ID = 10780713236, -- Merge.io Universe/GameId
	ENFORCE_GAME_ID = true,
	UI_LIB_URL = "https://gitlab.com/skyline-network-team/skyline-network/-/raw/main/Skyline%20Network/Skyline%20Network%20UI.luau?ref_type=heads",
}

if CONFIG.ENFORCE_GAME_ID and game.GameId ~= CONFIG.GAME_ID then
	warn(("[Merge.io] Expected GameId %d, got %d — aborting load."):format(CONFIG.GAME_ID, game.GameId))
	return
end

local genv = getgenv()
if type(genv.MERGE_CLEANUP) == "function" then
	pcall(genv.MERGE_CLEANUP)
end

local SN = assert(loadstring(game:HttpGet(CONFIG.UI_LIB_URL)), "[Merge.io] Failed to load UI library")()

local Players = game:GetService("Players")
local RS = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local VirtualUser = game:GetService("VirtualUser")
local Rep = game:GetService("ReplicatedStorage")
local LP = Players.LocalPlayer
local Cam = workspace.CurrentCamera

local Blue = {
	Background = Color3.fromRGB(10, 16, 30),
	Sidebar = Color3.fromRGB(8, 13, 25),
	Element = Color3.fromRGB(18, 28, 52),
	ElementHover = Color3.fromRGB(26, 40, 72),
	Well = Color3.fromRGB(6, 10, 20),
	Text = Color3.fromRGB(235, 242, 255),
	SubText = Color3.fromRGB(140, 160, 200),
	Accent = Color3.fromRGB(56, 132, 255),
	Switch = Color3.fromRGB(56, 132, 255),
	Glass = 0,
}

local function N(t, c)
	SN:Notify({ Title = t, Content = tostring(c or ""), Duration = 3 })
end

local function wait(active, s)
	local t = os.clock()
	while active() and os.clock() - t < s do
		task.wait(0.1)
	end
end

local Ctl = require(LP:WaitForChild("PlayerScripts"):WaitForChild("Controllers"):WaitForChild("ControlsController"))
local Move = require(Rep:WaitForChild("Shared"):WaitForChild("Cubes"):WaitForChild("Move"))
local MS = LP:WaitForChild("PlayerGui"):WaitForChild("MainScreen")

genv.MERGE_INF = false
if not genv.MERGE_STEP2 then
	genv.MERGE_STEP2 = true
	local ostep = Move.step
	Move.step = function(a, ...)
		local r = ostep(a, ...)
		if type(a) == "table" and a.boost ~= nil and a.boosting ~= nil then
			local me = Cam.CameraSubject
			if me and math.abs(a.x - me.Position.X) < 6 and math.abs(a.z - me.Position.Z) < 6 then
				genv.MERGE_WORLD = select(4, ...)
				genv.MERGE_STATE = a
				if genv.MERGE_INF then
					a.boost = 1
				end
			end
		end
		return r
	end
end

local function myCube()
	local s = Cam.CameraSubject
	if s and s:IsA("MeshPart") and s.Parent and s.Parent.Name == "Snake" then
		return s
	end
end

local function view()
	for _, f in ipairs(workspace:GetChildren()) do
		if f.Name == "CubeView" and #f:GetChildren() > 0 then
			return f
		end
	end
end

local function flat(v)
	return Vector3.new(v.X, 0, v.Z)
end

local function dirTo(from, to)
	local d = flat(to - from)
	if d.Magnitude < 0.01 then
		return nil
	end
	return d.Unit
end

-- =========================================================
-- CUBE VALUE EXTRACTION (exact label/attribute + Size.X fallback)
-- =========================================================
local SUFFIX = { k = 1e3, m = 1e6, b = 1e9, t = 1e12, q = 1e15 }
local DIRECT_ATTRS = { "Value", "Number", "Amount", "Score", "Mass", "SizeValue" }
local TIER_ATTRS = { "Tier", "Level", "Power", "Exponent" }
local valCache = setmetatable({}, { __mode = "k" })

local function parseValueText(str)
	if type(str) ~= "string" then
		return nil
	end
	local clean = str:gsub(",", ""):gsub("%s+", ""):lower()
	local num, suf = clean:match("^([%d%.]+)([kmbtq]?)$")
	if not num then
		return nil
	end
	local n = tonumber(num)
	if not n or n <= 0 then
		return nil
	end
	return suf ~= "" and (n * (SUFFIX[suf] or 1)) or n
end

local function formatShort(n)
	if not n then
		return "?"
	end
	if n >= 1e9 then
		return ("%.1fB"):format(n / 1e9)
	elseif n >= 1e6 then
		return ("%.1fM"):format(n / 1e6)
	elseif n >= 1e3 then
		return ("%.1fK"):format(n / 1e3)
	end
	return tostring(math.floor(n + 0.5))
end

local function readExactCubeValue(part)
	local sx = part.Size.X
	local cached = valCache[part]
	if cached then
		if cached.lbl and cached.lbl.Parent then
			local txt = cached.lbl.Text
			if txt ~= cached.lastTxt then
				cached.lastTxt = txt
				cached.val = parseValueText(txt)
			end
			if cached.val then
				return cached.val
			end
		elseif math.abs(cached.sx - sx) < 0.05 then
			return cached.val
		end
	end

	local val = nil
	local lbl = part:FindFirstChildWhichIsA("TextLabel", true)
	local lastTxt = nil
	if lbl and lbl.Text and lbl.Text ~= "" then
		lastTxt = lbl.Text
		val = parseValueText(lastTxt)
	end

	if not val then
		for _, attr in ipairs(DIRECT_ATTRS) do
			local a = part:GetAttribute(attr)
			if type(a) == "number" and a > 0 then
				val = a
				break
			elseif type(a) == "string" then
				local p = parseValueText(a)
				if p then
					val = p
					break
				end
			end
		end
	end

	if not val then
		for _, attr in ipairs(TIER_ATTRS) do
			local a = part:GetAttribute(attr)
			if type(a) == "number" and a >= 1 and a <= 60 then
				val = 2 ^ a
				break
			end
		end
	end

	valCache[part] = { sx = sx, val = val, lbl = lbl, lastTxt = lastTxt }
	return val
end

-- Distance from point P to segment A->B on the XZ plane
local function pointToSegDistXZ(ax, az, bx, bz, px, pz)
	local abx, abz = bx - ax, bz - az
	local lenSq = abx * abx + abz * abz
	if lenSq < 1e-4 then
		local dx, dz = px - ax, pz - az
		return math.sqrt(dx * dx + dz * dz), 0
	end
	local t = ((px - ax) * abx + (pz - az) * abz) / lenSq
	if t < 0 then
		t = 0
	elseif t > 1 then
		t = 1
	end
	local cx, cz = ax + abx * t, az + abz * t
	local dx, dz = px - cx, pz - cz
	return math.sqrt(dx * dx + dz * dz), t
end

-- =========================================================
-- PATHFINDER SETTINGS & STATE
-- =========================================================
local playOn, godOn, auraOn, auraR, godFarm = false, false, false, 60, false
local autoBoostOn, speedOn = false, false
local scanRadius = 280
local sizePriority = 6 -- 1 = favor closest, 10 = aggressively favor largest cubes
local boostForBig = true

local currentTarget = nil
local currentHeading = nil
local prevHeadPos = nil
local targetDebugText = "Target: idle"

local function segmentBlockedByThreat(mpX, mpZ, tx, tz, threatsList)
	for _, p in ipairs(threatsList) do
		local pp = p.Position
		local dist, t = pointToSegDistXZ(mpX, mpZ, tx, tz, pp.X, pp.Z)
		if t > 0.05 and dist < 26 + p.Size.X * 1.1 then
			return true
		end
	end
	return false
end

-- =========================================================
-- VALUE-OPTIMIZED 2-HOP + CORRIDOR PATHFINDER
-- =========================================================
local function scan(me, radius, safe)
	local v = view()
	if not v then
		targetDebugText = "Target: no view"
		return nil, nil, 0, false
	end

	local mp = me.Position
	local mpX, mpZ = mp.X, mp.Z
	local mySize = me.Size.X
	local maxEdibleSize = mySize * 1.001

	local danger = Vector3.zero
	local threats = 0
	local tl = {}

	-- Pass 1: Collect bigger enemy snake segments (threats)
	for _, c in ipairs(v:GetChildren()) do
		if c.Name == "Snake" and c ~= me.Parent then
			for _, p in ipairs(c:GetChildren()) do
				if p:IsA("MeshPart") and p.Position.Y > -500 and p.Size.X > maxEdibleSize then
					tl[#tl + 1] = p
					local off = flat(mp - p.Position)
					local d = off.Magnitude
					if d < 50 + p.Size.X and d > 0.01 then
						danger = danger + off.Unit * (1 / math.max(d, 1)) * 100
						threats = threats + 1
					end
				end
			end
		end
	end

	-- Pass 2: Gather edible cubes within scan radius (auto-fallback to whole map if local radius is empty)
	local function collectCubes(searchRad)
		local list = {}
		local exactCount = 0
		local minSz = 1e9
		for _, c in ipairs(v:GetChildren()) do
			if c.Name == "Cube" and c:IsA("BasePart") then
				local cp = c.Position
				if cp.Y > -500 and c.Size.X <= maxEdibleSize then
					local dx, dz = cp.X - mpX, cp.Z - mpZ
					local d = math.sqrt(dx * dx + dz * dz)
					if d < searchRad then
						local ok = true
						if safe then
							for _, p in ipairs(tl) do
								local pp = p.Position
								local tdx, tdz = cp.X - pp.X, cp.Z - pp.Z
								local margin = 80 + p.Size.X
								if (tdx * tdx + tdz * tdz) < (margin * margin) then
									ok = false
									break
								end
							end
						end
						if ok then
							local ex = readExactCubeValue(c)
							if ex then
								exactCount = exactCount + 1
							end
							local sz = c.Size.X
							if sz < minSz then
								minSz = sz
							end
							list[#list + 1] = {
								part = c,
								x = cp.X,
								z = cp.Z,
								d = d,
								sz = sz,
								exact = ex,
								ux = d > 0.01 and (dx / d) or 0,
								uz = d > 0.01 and (dz / d) or 0,
							}
						end
					end
				end
			end
		end
		return list, exactCount, minSz
	end

	local cands, exactCount, minSz = collectCubes(radius)
	if #cands == 0 and radius < 1e8 then
		cands, exactCount, minSz = collectCubes(1e9)
	end

	if #cands == 0 then
		currentTarget = nil
		targetDebugText = "Target: none"
		return nil, danger, threats, false
	end

	-- Use exact numeric values if the map exposes them, otherwise consistent exponential Size.X scaling
	local useExact = exactCount >= math.max(1, math.floor(#cands * 0.5))
	local alpha = 0.55 + sizePriority * 0.08 -- Exact value exponent (at 6 -> 1.03)
	local beta = 0.60 + sizePriority * 0.22 -- Size.X fallback exponent (at 6 -> 1.92)
	local turnCost = 14 + mySize * 1.4
	local hx = currentHeading and currentHeading.X or 0
	local hz = currentHeading and currentHeading.Z or 0
	local hasHeading = currentHeading ~= nil

	local maxWeight = 0
	for _, item in ipairs(cands) do
		local rawVal
		if useExact and item.exact then
			rawVal = item.exact
			item.weight = rawVal ^ alpha
		else
			-- Exponential scaling on Size.X so each tier strongly beats lower tiers
			local delta = math.max(0, item.sz - minSz)
			rawVal = 2 ^ (delta * beta)
			item.weight = rawVal
		end
		item.rawVal = rawVal
		if item.weight > maxWeight then
			maxWeight = item.weight
		end

		local dot = hasHeading and (item.ux * hx + item.uz * hz) or 0.5
		local turnPen = (1 - dot) * turnCost
		item.effD = item.d + turnPen + 8
		item.baseScore = item.weight / item.effD
	end

	-- Sort descending by single-cube value-per-distance rate
	table.sort(cands, function(a, b)
		return a.baseScore > b.baseScore
	end)

	-- Evaluate top K candidates with corridor sweep + 2-hop cluster lookahead
	local topK = math.min(#cands, 28)
	local corridorLimit = math.min(#cands, 90)
	local sweepWidthBase = mySize * 0.85 + 3.5

	local bestItem = nil
	local bestScore = -1

	for i = 1, topK do
		local A = cands[i]

		-- Skip cubes whose direct path slices right across a bigger snake
		if safe and #tl > 0 and segmentBlockedByThreat(mpX, mpZ, A.x, A.z, tl) then
			continue
		end

		-- Corridor bonus: free cubes eaten directly along the line from head -> A
		local corridorVal = 0
		for j = 1, corridorLimit do
			if j ~= i then
				local B = cands[j]
				if B.d < A.d then
					local perp, t = pointToSegDistXZ(mpX, mpZ, A.x, A.z, B.x, B.z)
					if t > 0.05 and t < 0.95 and perp <= (sweepWidthBase + B.sz * 0.45) then
						corridorVal = corridorVal + B.weight * 0.85
					end
				end
			end
		end

		local totalVal1 = A.weight + corridorVal
		local score = totalVal1 / A.effD

		-- 2-hop lookahead: check if eating A chains immediately into another high-value cube C
		for j = 1, topK do
			if j ~= i then
				local C = cands[j]
				local dx, dz = C.x - A.x, C.z - A.z
				local dAC = math.sqrt(dx * dx + dz * dz)
				if dAC > 0.5 and dAC < 115 then
					local dot2 = (dx / dAC) * A.ux + (dz / dAC) * A.uz
					local turn2 = (1 - dot2) * (turnCost * 0.7)
					local twoHopScore = (totalVal1 + C.weight * 0.85) / (A.effD + dAC + turn2)
					if twoHopScore > score then
						score = twoHopScore
					end
				end
			end
		end

		-- Stickiness hysteresis so the snake finishes eating its locked cube instead of jittering
		if A.part == currentTarget then
			score = score * 1.22
		end

		if score > bestScore then
			bestScore = score
			bestItem = A
		end
	end

	-- Fallback if every topK candidate had a blocked path
	if not bestItem then
		bestItem = cands[1]
	end

	currentTarget = bestItem.part
	local targetIsBig = (bestItem.weight >= maxWeight * 0.35) and (bestItem.sz >= mySize * 0.55)
	local valLabel = useExact and formatShort(bestItem.exact) or ("sz " .. ("%.1f"):format(bestItem.sz))
	targetDebugText = ("Target: %s (d=%d, %s)"):format(valLabel, math.floor(bestItem.d), useExact and "exact" or "size")

	return bestItem.part, danger, threats, targetIsBig
end

local cache = { t = 0 }
local function cachedScan(me, radius, safe)
	local now = os.clock()
	if cache.me ~= me or cache.safe ~= safe or cache.radius ~= radius or now - cache.t > 0.10 then
		local a, b, c, big = scan(me, radius, safe)
		cache = { t = now, me = me, safe = safe, radius = radius, a = a, b = b, c = c, big = big }
	end
	return cache.a, cache.b, cache.c, cache.big
end

local Window = SN:CreateWindow({
	Title = "Merge.io",
	Subtitle = "Custom Build v3.0",
	Theme = Blue,
	Size = UDim2.fromOffset(500, 420),
})

local alive = true

local function loop(sec, name, every, fn)
	sec:CreateToggle({
		Name = name,
		Callback = function(on, active)
			while alive and on and active() do
				pcall(fn, active)
				wait(function()
					return alive and active()
				end, every)
			end
		end,
	})
end

local steerLock = false
local lastPos, lastT, escapeUntil, escapeDir = nil, 0, 0, nil

local function clearDir(me, dir)
	local w, st = genv.MERGE_WORLD, genv.MERGE_STATE
	if not w or not st then
		return dir
	end
	local half = me.Size.X / 2 + 1
	local mp = me.Position
	local function free(d)
		for _, L in ipairs({ 6, 14, 24 }) do
			local ok, bl = pcall(Move.blocked, w, mp.X + d.X * L, mp.Z + d.Z * L, half)
			if ok and bl then
				return false
			end
		end
		return true
	end
	if free(dir) then
		return dir
	end
	local ang = { 0.4, -0.4, 0.8, -0.8, 1.2, -1.2, 1.7, -1.7, 2.3, -2.3, 3.14 }
	for _, a in ipairs(ang) do
		local c, s = math.cos(a), math.sin(a)
		local d = Vector3.new(dir.X * c - dir.Z * s, 0, dir.X * s + dir.Z * c)
		if free(d) then
			return d
		end
	end
	return dir
end

local function stepSteer()
	local me = myCube()
	if not me then
		Ctl.force(nil)
		prevHeadPos = nil
		return
	end
	local mp = me.Position

	-- Track actual heading vector from head movement for turn-cost calculation
	if prevHeadPos then
		local delta = flat(mp - prevHeadPos)
		if delta.Magnitude > 0.25 then
			currentHeading = delta.Unit
		end
	end
	prevHeadPos = mp

	local target, danger, threats = cachedScan(me, scanRadius, godFarm)
	local dir
	if (godOn or godFarm) and danger and threats > 0 and danger.Magnitude > 0 then
		dir = danger.Unit
	end
	if not dir and (playOn or godFarm) and target then
		dir = dirTo(mp, target.Position)
	end
	if not dir and auraOn then
		local t2 = cachedScan(me, auraR, false)
		if t2 then
			dir = dirTo(mp, t2.Position)
		end
	end
	if dir then
		local now = os.clock()
		if now < escapeUntil and escapeDir then
			dir = escapeDir
		else
			dir = clearDir(me, dir)
			if lastPos and now - lastT > 0.8 then
				if (flat(mp - lastPos)).Magnitude < 3 then
					local a = math.random() * 6.283
					escapeDir = Vector3.new(math.cos(a), 0, math.sin(a))
					escapeDir = clearDir(me, escapeDir)
					escapeUntil = now + 0.9
					dir = escapeDir
				end
				lastPos, lastT = mp, now
			elseif not lastPos then
				lastPos, lastT = mp, now
			end
		end
	else
		lastPos = nil
	end
	if dir then
		steerLock = true
		Ctl.force(dir)
	elseif steerLock then
		steerLock = false
		Ctl.force(nil)
	end
end

local steerConn
local function ensureSteer()
	if steerConn then
		return
	end
	steerConn = RS.Heartbeat:Connect(function()
		if not alive then
			return
		end
		if playOn or godOn or auraOn or godFarm then
			pcall(stepSteer)
		elseif steerLock then
			steerLock = false
			Ctl.force(nil)
		end
	end)
end
ensureSteer()

local Main = Window:CreateTab({ Name = "Main", Icon = "rocket" })
local m1 = Main:CreateSection("Speed")

local function holdBoost(on, active)
	while alive and on and active() do
		pcall(Ctl.press, "boost", true)
		task.wait(0.25)
	end
	if not autoBoostOn and not speedOn then
		pcall(Ctl.press, "boost", false)
	end
end

m1:CreateToggle({
	Name = "Infinite boost capacity",
	Callback = function(on)
		genv.MERGE_INF = on
	end,
})
m1:CreateToggle({
	Name = "Auto boost",
	Callback = function(on, active)
		autoBoostOn = on
		holdBoost(on, active)
	end,
})
m1:CreateToggle({
	Name = "Speed (infinite boost + always boosting)",
	Callback = function(on, active)
		speedOn = on
		genv.MERGE_INF = on or godFarm
		holdBoost(on, active)
		if not on and not godFarm then
			genv.MERGE_INF = false
		end
	end,
})

local m3 = Main:CreateSection("Play")
local lblTarget = m3:CreateLabel("Target: idle")
task.spawn(function()
	while alive and task.wait(0.35) do
		pcall(function()
			lblTarget:SetText(targetDebugText)
		end)
	end
end)

m3:CreateToggle({
	Name = "Smart auto play",
	Callback = function(on, active)
		godFarm = on
		if on then
			genv.MERGE_INF = true
		elseif not speedOn then
			genv.MERGE_INF = false
		end
		while alive and on and active() do
			local me = myCube()
			local wantBoost = autoBoostOn or speedOn
			if not wantBoost and me then
				local _, _, th, targetIsBig = cachedScan(me, scanRadius, godFarm)
				local flee = th and th > 0
				wantBoost = flee or (boostForBig and targetIsBig)
			end
			pcall(Ctl.press, "boost", wantBoost)
			task.wait(0.2)
		end
		if not autoBoostOn and not speedOn then
			pcall(Ctl.press, "boost", false)
		end
		if not on and not speedOn then
			genv.MERGE_INF = false
		end
	end,
})
m3:CreateToggle({
	Name = "Boost for big cubes (in Smart auto play)",
	Default = true,
	Callback = function(on)
		boostForBig = on
	end,
})
m3:CreateSlider({
	Name = "Big cube priority (1=nearest, 10=largest)",
	Min = 1,
	Max = 10,
	Default = 6,
	Step = 1,
	Callback = function(n)
		sizePriority = n
	end,
})
m3:CreateSlider({
	Name = "Scan radius",
	Min = 80,
	Max = 600,
	Default = 280,
	Step = 20,
	Callback = function(n)
		scanRadius = n
	end,
})
m3:CreateToggle({ Name = "Auto play", Callback = function(on) playOn = on end })
m3:CreateToggle({ Name = "Auto evade", Callback = function(on) godOn = on end })
m3:CreateToggle({ Name = "Block aura (pull toward blocks in radius)", Callback = function(on) auraOn = on end })
m3:CreateSlider({ Name = "Aura radius", Min = 10, Max = 400, Default = 60, Step = 5, Callback = function(n) auraR = n end })

local Up = Window:CreateTab({ Name = "Upgrades", Icon = "gem" })
local u1 = Up:CreateSection("Points")
local names = { "Speed", "Boost Tank", "Boost Recharge", "Magnet", "Agility", "Cooldown" }
local pick = { true, true, true, true, true, true }

local function points()
	local ok, n = pcall(function()
		return tonumber(MS.HudScreen.Top.Stats.Badge.Count.Text)
	end)
	return ok and n or 0
end

local lblPts = u1:CreateLabel("Points: ?")
task.spawn(function()
	while alive and task.wait(1) do
		pcall(function()
			lblPts:SetText("Points: " .. points())
		end)
	end
end)

for i, n in ipairs(names) do
	u1:CreateToggle({
		Name = "Select points use on: " .. n,
		Default = true,
		Callback = function(on)
			pick[i] = on
		end,
	})
end

local function spend()
	for i = 1, 6 do
		if pick[i] and points() > 0 then
			pcall(Ctl.press, "stat" .. i, true)
			pcall(Ctl.press, "stat" .. i, false)
			task.wait(0.25)
		end
	end
end

loop(u1, "Auto spend points", 1.5, spend)
u1:CreateButton({ Name = "Spend points now", Callback = spend })

local Rew = Window:CreateTab({ Name = "Rewards", Icon = "gift" })
local r1 = Rew:CreateSection("Playtime")

local function claimGifts()
	local g = MS:FindFirstChild("PlaytimeScreen")
	g = g and g.Window.Content.Gifts
	if not g then
		return
	end
	for _, gift in ipairs(g:GetChildren()) do
		local b = gift:FindFirstChild("ClaimButton")
		local lock = gift:FindFirstChild("Lock")
		local check = gift:FindFirstChild("Check")
		if b and not (lock and lock.Visible) and not (check and check.Visible) then
			for _, c in ipairs(getconnections(b.Activated)) do
				pcall(function()
					c:Fire()
				end)
			end
			task.wait(0.3)
		end
	end
end

loop(r1, "Auto claim playtime gifts", 20, claimGifts)
r1:CreateButton({ Name = "Claim playtime gifts now", Callback = claimGifts })

local Lvl = Window:CreateTab({ Name = "Level", Icon = "crosshair" })
local l1 = Lvl:CreateSection("Level")
local lvAmt = 50
l1:CreateSlider({ Name = "Set level amount", Min = 1, Max = 999, Default = 50, Step = 1, Callback = function(n) lvAmt = n end })

local function setLevel()
	local t = MS.HudScreen.Top
	t.Level.Text = "Level " .. lvAmt
end

l1:CreateButton({
	Name = "Set level (visual)",
	Callback = function()
		pcall(setLevel)
		N("Level", "Visual level set to " .. lvAmt)
	end,
})
loop(l1, "Keep visual level", 0.5, setLevel)

local Vis = Window:CreateTab({ Name = "Visuals", Icon = "eye" })
local v1 = Vis:CreateSection("ESP")
local hl = {}

v1:CreateToggle({
	Name = "Cube threat ESP (red = bigger, green = smaller)",
	Callback = function(on, active)
		if not on then
			for _, h in pairs(hl) do
				h:Destroy()
			end
			hl = {}
			return
		end
		while alive and active() do
			local me = myCube()
			local v = view()
			if me and v then
				local seen = {}
				for _, c in ipairs(v:GetChildren()) do
					if c.Name == "Snake" and c ~= me.Parent then
						for _, p in ipairs(c:GetChildren()) do
							if p:IsA("MeshPart") and p.Position.Y > -500 then
								seen[p] = true
								local h = hl[p]
								if not h then
									h = Instance.new("Highlight")
									h.FillTransparency = 0.5
									h.Parent = p
									hl[p] = h
								end
								h.FillColor = p.Size.X > me.Size.X * 1.001
									and Color3.fromRGB(255, 60, 60)
									or Color3.fromRGB(60, 255, 120)
							end
						end
					end
				end
				for p, h in pairs(hl) do
					if not seen[p] then
						h:Destroy()
						hl[p] = nil
					end
				end
			end
			task.wait(0.4)
		end
	end,
})

local oldL
v1:CreateToggle({
	Name = "Fullbright",
	Callback = function(on, active)
		if not on then
			if oldL then
				Lighting.Brightness, Lighting.ClockTime, Lighting.FogEnd, Lighting.GlobalShadows, Lighting.Ambient =
					oldL.b, oldL.c, oldL.f, oldL.g, oldL.a
				oldL = nil
			end
			return
		end
		oldL = {
			b = Lighting.Brightness,
			c = Lighting.ClockTime,
			f = Lighting.FogEnd,
			g = Lighting.GlobalShadows,
			a = Lighting.Ambient,
		}
		while alive and active() do
			Lighting.Brightness, Lighting.ClockTime, Lighting.FogEnd, Lighting.GlobalShadows, Lighting.Ambient =
				2, 14, 1e6, false, Color3.new(1, 1, 1)
			task.wait(0.5)
		end
	end,
})

local fovOn, fovVal = false, 70
v1:CreateToggle({
	Name = "Custom FOV",
	Callback = function(on, active)
		fovOn = on
		while alive and on and active() do
			Cam.FieldOfView = fovVal
			task.wait(0.1)
		end
	end,
})
v1:CreateSlider({ Name = "FOV", Min = 30, Max = 120, Default = 70, Step = 1, Callback = function(n) fovVal = n end })

local Set = Window:CreateTab({ Name = "Settings", Icon = "settings" })
local s = Set:CreateSection("Misc")
local idle

s:CreateToggle({
	Name = "Anti AFK",
	Callback = function(on, active)
		if idle then
			idle:Disconnect()
			idle = nil
		end
		if not on then
			return
		end
		idle = LP.Idled:Connect(function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton2(Vector2.new())
		end)
		while alive and active() do
			wait(function()
				return alive and active()
			end, 30)
		end
	end,
})

s:CreateToggle({
	Name = "Uncap FPS",
	Callback = function(on)
		if setfpscap then
			setfpscap(on and 1000 or 60)
		end
	end,
})

s:CreateButton({
	Name = "Server Hop",
	Callback = function()
		local ok, res = pcall(function()
			return HttpService:JSONDecode(
				game:HttpGet(
					("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Desc&limit=100&excludeFullGames=true"):format(
						game.PlaceId
					)
				)
			)
		end)
		if not (ok and res and res.data) then
			N("Server", "Could not fetch server list")
			return
		end
		local list = {}
		for _, v in ipairs(res.data) do
			if v.id ~= game.JobId and v.playing < v.maxPlayers then
				list[#list + 1] = v
			end
		end
		if #list == 0 then
			N("Server", "No suitable server")
			return
		end
		TeleportService:TeleportToPlaceInstance(game.PlaceId, list[math.random(#list)].id, LP)
	end,
})

s:CreateButton({
	Name = "Rejoin",
	Callback = function()
		TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LP)
	end,
})

s:CreateButton({
	Name = "Copy Job Id",
	Callback = function()
		if setclipboard then
			setclipboard(game.JobId)
		end
		N("Server", game.JobId)
	end,
})

-- Cleanly tear down connections & visuals when you reload a newer version from GitHub
genv.MERGE_CLEANUP = function()
	alive = false
	playOn, godOn, auraOn, godFarm = false, false, false, false
	autoBoostOn, speedOn = false, false
	currentTarget, currentHeading, prevHeadPos = nil, nil, nil
	genv.MERGE_INF = false
	if steerConn then
		steerConn:Disconnect()
		steerConn = nil
	end
	if idle then
		idle:Disconnect()
		idle = nil
	end
	pcall(Ctl.force, nil)
	pcall(Ctl.press, "boost", false)
	for _, h in pairs(hl) do
		pcall(function()
			h:Destroy()
		end)
	end
	hl = {}
	if oldL then
		Lighting.Brightness, Lighting.ClockTime, Lighting.FogEnd, Lighting.GlobalShadows, Lighting.Ambient =
			oldL.b, oldL.c, oldL.f, oldL.g, oldL.a
		oldL = nil
	end
	if Window and type(Window.Destroy) == "function" then
		pcall(function()
			Window:Destroy()
		end)
	end
end

SN:Notify({ Title = "Merge.io", Content = "Custom build v3.0 loaded", Duration = 3 })
