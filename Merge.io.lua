-- Merge.io — Standalone Merged Script (v4.0 — Wall-Aware Pathfinder + Predictive Threat Evasion)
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
-- PATHFINDER & EVASION SETTINGS / STATE
-- =========================================================
local playOn, godOn, auraOn, auraR, godFarm = false, false, false, 60, false
local autoBoostOn, speedOn = false, false
local scanRadius = 280
local sizePriority = 6 -- 1 = favor closest, 10 = aggressively favor largest cubes
local fleeRadius = 95 -- Surface-to-surface gap (studs) to trigger threat evasion
local boostForBig = true

local currentTarget = nil
local currentHeading = nil
local prevHeadPos = nil
local targetDebugText = "Target: idle"

-- Anti-circle & unreachable-target tracking
local unreachableCubes = setmetatable({}, { __mode = "k" }) -- [part] = expireTime
local lockPart = nil
local lockStartT = 0
local lockBestDist = 1e9
local lockLastProgressT = 0
local trailBuf = {}
local lastTrailT = 0
local antiCircleUntil = 0
local antiCircleDir = nil

-- Real-time enemy velocity tracking (weak keys so destroyed parts GC cleanly)
local enemyVelCache = setmetatable({}, { __mode = "k" }) -- [part] = { x, z, vx, vz, t }

-- Precomputed 16 unit directions around the XZ compass (22.5 deg steps)
local RAYS_16 = {}
for i = 0, 15 do
	local a = (i / 16) * math.pi * 2
	RAYS_16[i + 1] = Vector3.new(math.cos(a), 0, math.sin(a))
end

-- =========================================================
-- WALL RAYCASTING HELPERS
-- =========================================================
local function isPointBlocked(w, x, z, half)
	if not w then
		return false
	end
	local ok, bl = pcall(Move.blocked, w, x, z, half)
	return ok and bl == true
end

-- Returns true if any wall lies strictly between (ax, az) and (bx, bz)
local function isSegmentBlockedByWall(w, ax, az, bx, bz, half, stopEarly)
	if not w then
		return false
	end
	local dx, dz = bx - ax, bz - az
	local dist = math.sqrt(dx * dx + dz * dz)
	local maxCheck = math.min(dist - (stopEarly or 0), 170)
	if maxCheck <= 6 then
		return false
	end
	local ux, uz = dx / dist, dz / dist
	local step = math.max(6, half * 1.15)
	local d = step
	while d <= maxCheck do
		if isPointBlocked(w, ax + ux * d, az + uz * d, half) then
			return true
		end
		d = d + step
	end
	if isPointBlocked(w, ax + ux * maxCheck, az + uz * maxCheck, half) then
		return true
	end
	return false
end

-- How far (0..maxDist) a ray is free of walls
local function wallClearance(w, x, z, dir, half, maxDist)
	if not w then
		return maxDist
	end
	local step = math.max(6, half * 1.1)
	local d = step
	while d <= maxDist do
		if isPointBlocked(w, x + dir.X * d, z + dir.Z * d, half) then
			return d - step
		end
		d = d + step
	end
	return maxDist
end

-- =========================================================
-- REAL-TIME PREDICTIVE THREAT SCANNER (runs every Heartbeat)
-- =========================================================
local function evaluateThreats(me)
	local v = view()
	if not v then
		return {}, false, 1e9, 0
	end

	local now = os.clock()
	local mp = me.Position
	local mpX, mpZ = mp.X, mp.Z
	local mySize = me.Size.X
	local myHalf = mySize * 0.5
	-- Treat equal-sized and larger snakes (>= 97% of our size) as lethal threats
	local threatSizeFloor = mySize * 0.97

	local threatsList = {}
	local inDanger = false
	local closestGap = 1e9
	local activeThreatCount = 0

	for _, c in ipairs(v:GetChildren()) do
		if c.Name == "Snake" and c ~= me.Parent then
			for _, p in ipairs(c:GetChildren()) do
				if p:IsA("MeshPart") and p.Position.Y > -500 and p.Size.X >= threatSizeFloor then
					local pp = p.Position
					local px, pz = pp.X, pp.Z
					local pSize = p.Size.X
					local pHalf = pSize * 0.5

					-- Estimate instantaneous velocity with smoothing + speed clamp
					local vx, vz = 0, 0
					local prev = enemyVelCache[p]
					if prev then
						local dt = now - prev.t
						if dt > 0.015 and dt < 0.6 then
							local ivx = (px - prev.x) / dt
							local ivz = (pz - prev.z) / dt
							local spd = math.sqrt(ivx * ivx + ivz * ivz)
							if spd <= 200 then
								vx = prev.vx * 0.45 + ivx * 0.55
								vz = prev.vz * 0.45 + ivz * 0.55
							end
						elseif dt <= 0.015 then
							vx, vz = prev.vx, prev.vz
						end
					end
					enemyVelCache[p] = { x = px, z = pz, vx = vx, vz = vz, t = now }

					local dx, dz = mpX - px, mpZ - pz
					local dist = math.sqrt(dx * dx + dz * dz)
					local gap = dist - (myHalf + pHalf)

					-- Predict enemy position 0.55s ahead to catch boosting head-on rushes early
					local fx, fz = px + vx * 0.55, pz + vz * 0.55
					local fdx, fdz = mpX - fx, mpZ - fz
					local fGap = math.sqrt(fdx * fdx + fdz * fdz) - (myHalf + pHalf)

					-- Extra early warning if the enemy segment is actively closing toward us
					local closingSpeed = 0
					if dist > 0.1 then
						closingSpeed = (vx * (dx / dist)) + (vz * (dz / dist))
					end
					local triggerGap = fleeRadius + math.max(0, closingSpeed * 0.55)
					local effGap = math.min(gap, fGap)

					threatsList[#threatsList + 1] = {
						part = p,
						x = px,
						z = pz,
						vx = vx,
						vz = vz,
						fx = fx,
						fz = fz,
						sz = pSize,
						half = pHalf,
						gap = gap,
						effGap = effGap,
						closing = closingSpeed,
					}

					if effGap < closestGap then
						closestGap = effGap
					end
					if effGap < triggerGap then
						inDanger = true
						activeThreatCount = activeThreatCount + 1
					end
				end
			end
		end
	end

	return threatsList, inDanger, closestGap, activeThreatCount
end

-- =========================================================
-- 16-RAY SAFE STEERING (Wall-free + Threat-safe)
-- =========================================================
local function pickBestSafeDir(me, preferredDir, threatsList, fleeing)
	local w = genv.MERGE_WORLD
	local mp = me.Position
	local mpX, mpZ = mp.X, mp.Z
	local myHalf = me.Size.X * 0.5 + 1.5
	local lookDist = fleeing and 56 or 44

	local bestDir = preferredDir or currentHeading or RAYS_16[1]
	local bestScore = -1e18

	for _, ray in ipairs(RAYS_16) do
		local clearD = wallClearance(w, mpX, mpZ, ray, myHalf, lookDist)
		local score = 0

		-- Strong penalty if a wall blocks us in the near term
		if clearD < 14 then
			score = score - 5000 + clearD * 80
		elseif clearD < lookDist then
			score = score - (lookDist - clearD) * 28
		else
			score = score + 180
		end

		-- Evaluate safety against all nearby threat segments along this ray (now & 0.55s ahead)
		local minThreatGap = 1e9
		if #threatsList > 0 then
			local sampleDist = math.min(clearD, fleeing and 44 or 32)
			local sx1, sz1 = mpX + ray.X * math.min(sampleDist, 18), mpZ + ray.Z * math.min(sampleDist, 18)
			local sx2, sz2 = mpX + ray.X * sampleDist, mpZ + ray.Z * sampleDist
			for _, th in ipairs(threatsList) do
				if th.effGap < fleeRadius + 110 then
					local d1 = math.sqrt((sx1 - th.x) ^ 2 + (sz1 - th.z) ^ 2) - (myHalf + th.half)
					local d2 = math.sqrt((sx2 - th.fx) ^ 2 + (sz2 - th.fz) ^ 2) - (myHalf + th.half)
					local g = math.min(d1, d2)
					if g < minThreatGap then
						minThreatGap = g
					end
					-- Add repulsion for every close threat so we don't flee from one snake into another
					if g < fleeRadius + 30 then
						score = score - ((fleeRadius + 30 - g) * (fleeing and 26 or 14))
					end
				end
			end
			if minThreatGap < 1e8 then
				score = score + math.min(minThreatGap, 160) * (fleeing and 18 or 6)
			end
		end

		-- Prefer continuing near current heading (avoid slow hairpin turns into a pursuer)
		if currentHeading then
			local hDot = ray.X * currentHeading.X + ray.Z * currentHeading.Z
			score = score + hDot * (fleeing and 95 or 45)
		end

		-- Alignment with desired target direction when not fleeing
		if preferredDir and not fleeing then
			local pDot = ray.X * preferredDir.X + ray.Z * preferredDir.Z
			score = score + pDot * 650
		end

		if score > bestScore then
			bestScore = score
			bestDir = ray
		end
	end

	return bestDir
end

local function segmentBlockedByThreat(mpX, mpZ, tx, tz, myHalf, threatsList)
	for _, th in ipairs(threatsList) do
		if th.effGap < fleeRadius + 160 then
			local margin = 38 + myHalf + th.half
			local dist1, t1 = pointToSegDistXZ(mpX, mpZ, tx, tz, th.x, th.z)
			if t1 > 0.04 and dist1 < margin then
				return true
			end
			local dist2, t2 = pointToSegDistXZ(mpX, mpZ, tx, tz, th.fx, th.fz)
			if t2 > 0.04 and dist2 < margin then
				return true
			end
		end
	end
	return false
end

-- =========================================================
-- VALUE-OPTIMIZED, WALL-AWARE 2-HOP + CORRIDOR PATHFINDER
-- =========================================================
local function scanCubes(me, radius, safe, threatsList)
	local v = view()
	if not v then
		return nil, false, "Target: no view"
	end

	local now = os.clock()
	local w = genv.MERGE_WORLD
	local mp = me.Position
	local mpX, mpZ = mp.X, mp.Z
	local mySize = me.Size.X
	local myHalf = mySize * 0.5 + 1.2
	local maxEdibleSize = mySize * 1.001

	local function collectCubes(searchRad)
		local list = {}
		local exactCount = 0
		local minSz = 1e9
		for _, c in ipairs(v:GetChildren()) do
			if c.Name == "Cube" and c:IsA("BasePart") then
				-- Skip temporarily blacklisted unreachable cubes
				local banUntil = unreachableCubes[c]
				if banUntil and now < banUntil then
					continue
				end

				local cp = c.Position
				if cp.Y > -500 and c.Size.X <= maxEdibleSize then
					local dx, dz = cp.X - mpX, cp.Z - mpZ
					local d = math.sqrt(dx * dx + dz * dz)
					if d < searchRad then
						local ok = true
						if safe and #threatsList > 0 then
							for _, th in ipairs(threatsList) do
								local margin = fleeRadius + th.half + 20
								local tdx1, tdz1 = cp.X - th.x, cp.Z - th.z
								if (tdx1 * tdx1 + tdz1 * tdz1) < (margin * margin) then
									ok = false
									break
								end
								local tdx2, tdz2 = cp.X - th.fx, cp.Z - th.fz
								if (tdx2 * tdx2 + tdz2 * tdz2) < (margin * margin) then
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
		return nil, false, "Target: none safe"
	end

	local useExact = exactCount >= math.max(1, math.floor(#cands * 0.5))
	local alpha = 0.55 + sizePriority * 0.08
	local beta = 0.60 + sizePriority * 0.22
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

	table.sort(cands, function(a, b)
		return a.baseScore > b.baseScore
	end)

	local topK = math.min(#cands, 32)
	local corridorLimit = math.min(#cands, 90)
	local sweepWidthBase = mySize * 0.85 + 3.5

	local bestItem = nil
	local bestScore = -1
	local wallSkipped = 0

	for i = 1, topK do
		local A = cands[i]

		-- 1. Reject cubes behind walls / inside walled enclosures!
		if w and isSegmentBlockedByWall(w, mpX, mpZ, A.x, A.z, myHalf, mySize * 0.65 + A.sz * 0.5) then
			wallSkipped = wallSkipped + 1
			continue
		end

		-- 2. Reject cubes whose straight line crosses an enemy threat
		if safe and #threatsList > 0 and segmentBlockedByThreat(mpX, mpZ, A.x, A.z, myHalf, threatsList) then
			continue
		end

		-- 3. Corridor sweep bonus: edible cubes on the line head -> A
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

		-- 4. 2-hop cluster lookahead (only chain into C if A->C is also wall-free)
		for j = 1, topK do
			if j ~= i then
				local C = cands[j]
				local dx, dz = C.x - A.x, C.z - A.z
				local dAC = math.sqrt(dx * dx + dz * dz)
				if dAC > 0.5 and dAC < 115 then
					if not (w and isSegmentBlockedByWall(w, A.x, A.z, C.x, C.z, myHalf, mySize * 0.65 + C.sz * 0.5)) then
						local dot2 = (dx / dAC) * A.ux + (dz / dAC) * A.uz
						local turn2 = (1 - dot2) * (turnCost * 0.7)
						local twoHopScore = (totalVal1 + C.weight * 0.85) / (A.effD + dAC + turn2)
						if twoHopScore > score then
							score = twoHopScore
						end
					end
				end
			end
		end

		-- Lock-on hysteresis
		if A.part == currentTarget then
			score = score * 1.18
		end

		if score > bestScore then
			bestScore = score
			bestItem = A
		end
	end

	-- IMPORTANT: If every top candidate was blocked by walls or threats, return nil
	-- so stepSteer cruises in open safe space instead of circling a wall or diving into an enemy!
	if not bestItem then
		currentTarget = nil
		return nil, false, ("Cruising open (skipped %d wall/threat)"):format(wallSkipped)
	end

	currentTarget = bestItem.part
	local targetIsBig = (bestItem.weight >= maxWeight * 0.35) and (bestItem.sz >= mySize * 0.55)
	local valLabel = useExact and formatShort(bestItem.exact) or ("sz " .. ("%.1f"):format(bestItem.sz))
	local label = ("Target: %s (d=%d, %s)"):format(valLabel, math.floor(bestItem.d), useExact and "exact" or "size")

	return bestItem.part, targetIsBig, label
end

local cubeCache = { t = 0 }
local function cachedCubeScan(me, radius, safe, threatsList)
	local now = os.clock()
	if
		cubeCache.me ~= me
		or cubeCache.safe ~= safe
		or cubeCache.radius ~= radius
		or (cubeCache.part and (not cubeCache.part.Parent or (unreachableCubes[cubeCache.part] and now < unreachableCubes[cubeCache.part])))
		or now - cubeCache.t > 0.10
	then
		local part, big, lbl = scanCubes(me, radius, safe, threatsList)
		cubeCache = { t = now, me = me, safe = safe, radius = radius, part = part, big = big, lbl = lbl }
	end
	return cubeCache.part, cubeCache.big, cubeCache.lbl
end

-- =========================================================
-- ANTI-CIRCLE & TARGET PROGRESS WATCHDOG
-- =========================================================
local function updateCircleAndTargetWatchdog(me, target, threatsList)
	local now = os.clock()
	local mp = me.Position

	-- 1. Target progress watchdog: blacklist cube if we fail to close distance for > 1.8s
	if target and target.Parent then
		local dist = flat(target.Position - mp).Magnitude
		if target ~= lockPart then
			lockPart = target
			lockStartT = now
			lockBestDist = dist
			lockLastProgressT = now
		else
			if dist < lockBestDist - 3.5 then
				lockBestDist = dist
				lockLastProgressT = now
			elseif (now - lockLastProgressT > 1.8) or (now - lockStartT > 4.5) then
				-- Cannot reach this cube cleanly — blacklist it for 12s
				unreachableCubes[target] = now + 12
				currentTarget = nil
				lockPart = nil
				cubeCache.t = 0
				return true
			end
		end
	else
		lockPart = nil
	end

	-- 2. Orbit / circle detector: track head trail over last 2.4 seconds
	if now - lastTrailT >= 0.2 then
		lastTrailT = now
		trailBuf[#trailBuf + 1] = { x = mp.X, z = mp.Z, t = now }
		while #trailBuf > 0 and (now - trailBuf[1].t) > 2.4 do
			table.remove(trailBuf, 1)
		end
		if #trailBuf >= 9 then
			local pathLen = 0
			for i = 2, #trailBuf do
				local dx = trailBuf[i].x - trailBuf[i - 1].x
				local dz = trailBuf[i].z - trailBuf[i - 1].z
				pathLen = pathLen + math.sqrt(dx * dx + dz * dz)
			end
			local first, last = trailBuf[1], trailBuf[#trailBuf]
			local netDisp = math.sqrt((last.x - first.x) ^ 2 + (last.z - first.z) ^ 2)
			-- Moving in a loop (high path length, tiny net progress) OR physically wedged
			if (pathLen > 24 and netDisp < 18) or (pathLen < 4) then
				if target then
					unreachableCubes[target] = now + 15
				end
				currentTarget = nil
				lockPart = nil
				cubeCache.t = 0
				trailBuf = {}
				antiCircleDir = pickBestSafeDir(me, nil, threatsList, false)
				antiCircleUntil = now + 1.25
				return true
			end
		end
	end

	return false
end

local Window = SN:CreateWindow({
	Title = "Merge.io",
	Subtitle = "Custom Build v4.0",
	Theme = Blue,
	Size = UDim2.fromOffset(500, 440),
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
local boostHeldBySteer = false

local function setBoostState(want)
	if want ~= boostHeldBySteer then
		boostHeldBySteer = want
		pcall(Ctl.press, "boost", want)
	elseif want then
		-- Keep refreshing press periodically if needed by game controller
		pcall(Ctl.press, "boost", true)
	end
end

local function stepSteer()
	local me = myCube()
	if not me then
		if steerLock then
			steerLock = false
			Ctl.force(nil)
		end
		prevHeadPos = nil
		lockPart = nil
		trailBuf = {}
		return
	end

	local now = os.clock()
	local mp = me.Position

	-- Track actual heading vector from head movement
	if prevHeadPos then
		local delta = flat(mp - prevHeadPos)
		if delta.Magnitude > 0.2 then
			currentHeading = delta.Unit
		end
	end
	prevHeadPos = mp

	-- 1. REAL-TIME threat check EVERY Heartbeat (zero cache delay!)
	local threatsList, inDanger, closestGap, threatCount = evaluateThreats(me)

	local dir = nil
	local wantBoost = autoBoostOn or speedOn

	if (godOn or godFarm) and inDanger then
		-- HIGHEST PRIORITY: Evade immediately using 16-ray wall+threat-aware escape
		antiCircleUntil = 0 -- Never let anti-circle override life-saving evasion
		dir = pickBestSafeDir(me, nil, threatsList, true)
		if godFarm then
			genv.MERGE_INF = true
			wantBoost = true
		end
		targetDebugText = ("FLEEING (%d threat%s, gap=%d)"):format(
			threatCount,
			threatCount == 1 and "" or "s",
			math.floor(closestGap)
		)
	elseif now < antiCircleUntil and antiCircleDir then
		-- Breaking out of a detected circle / stuck pocket
		dir = pickBestSafeDir(me, antiCircleDir, threatsList, false)
		targetDebugText = "Breaking circle (moving to open area)"
	else
		local target, targetIsBig, lbl = nil, false, "Target: idle"
		if playOn or godFarm then
			target, targetIsBig, lbl = cachedCubeScan(me, scanRadius, godFarm, threatsList)
			if updateCircleAndTargetWatchdog(me, target, threatsList) then
				-- Blacklisted or broke circle — immediately re-pick open safe direction this frame
				dir = antiCircleDir or pickBestSafeDir(me, nil, threatsList, false)
				lbl = "Skipped unreachable cube"
			elseif target and target.Parent then
				local rawDir = dirTo(mp, target.Position)
				if rawDir then
					local w = genv.MERGE_WORLD
					local myHalf = me.Size.X * 0.5 + 1.5
					-- Only curve around an immediate obstacle/threat if rawDir isn't cleanly open
					if isPointBlocked(w, mp.X + rawDir.X * 12, mp.Z + rawDir.Z * 12, myHalf)
						or isPointBlocked(w, mp.X + rawDir.X * 24, mp.Z + rawDir.Z * 24, myHalf)
					then
						dir = pickBestSafeDir(me, rawDir, threatsList, false)
					else
						dir = rawDir
					end
				end
				if godFarm and boostForBig and targetIsBig then
					wantBoost = true
				end
			else
				-- No safe/wall-free cube right now — cruise smoothly into open safe space
				dir = pickBestSafeDir(me, currentHeading, threatsList, false)
			end
			targetDebugText = lbl
		elseif auraOn then
			local t2, _, lbl2 = cachedCubeScan(me, auraR, false, threatsList)
			if t2 and t2.Parent then
				dir = pickBestSafeDir(me, dirTo(mp, t2.Position), threatsList, false)
			end
			targetDebugText = lbl2
		end
	end

	-- Apply steering + instant boost response
	if dir then
		steerLock = true
		Ctl.force(dir)
	elseif steerLock then
		steerLock = false
		Ctl.force(nil)
	end

	if godFarm or autoBoostOn or speedOn then
		setBoostState(wantBoost)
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
	if not autoBoostOn and not speedOn and not godFarm then
		setBoostState(false)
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
	while alive and task.wait(0.25) do
		pcall(function()
			lblTarget:SetText(targetDebugText)
		end)
	end
end)

m3:CreateToggle({
	Name = "Smart auto play",
	Callback = function(on)
		godFarm = on
		if on then
			genv.MERGE_INF = true
		else
			if not speedOn then
				genv.MERGE_INF = false
			end
			if not autoBoostOn and not speedOn then
				setBoostState(false)
			end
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
	Name = "Flee distance (studs from threats)",
	Min = 50,
	Max = 200,
	Default = 95,
	Step = 5,
	Callback = function(n)
		fleeRadius = n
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
								h.FillColor = p.Size.X >= me.Size.X * 0.97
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
	lockPart, antiCircleDir, antiCircleUntil = nil, nil, 0
	trailBuf = {}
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

SN:Notify({ Title = "Merge.io", Content = "Custom build v4.0 loaded", Duration = 3 })
