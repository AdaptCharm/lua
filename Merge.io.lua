-- Merge.io — Standalone Merged Script (v7.0 — Precision Apex Turn-Braking + Zero-False-Flee Juking + High-Efficiency Hunter)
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
-- CUBE / SNAKE VALUE EXTRACTION (Labels + Attributes + ValueObjects + Size.X)
-- =========================================================
local SUFFIX = { k = 1e3, m = 1e6, b = 1e9, t = 1e12, q = 1e15 }
local valCache = setmetatable({}, { __mode = "k" })

local function parseValueText(str)
	if type(str) ~= "string" or str == "" then
		return nil
	end
	local clean = str:gsub("<[^>]+>", ""):gsub(",", ""):gsub("%s+", ""):lower()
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
	if n >= 1e12 then
		return ("%.1fT"):format(n / 1e12)
	elseif n >= 1e9 then
		return ("%.1fB"):format(n / 1e9)
	elseif n >= 1e6 then
		return ("%.1fM"):format(n / 1e6)
	elseif n >= 1e3 then
		return ("%.1fK"):format(n / 1e3)
	end
	return tostring(math.floor(n + 0.5))
end

local function findNumericLabel(container)
	if not container then
		return nil, nil, nil
	end
	for _, desc in ipairs(container:GetDescendants()) do
		if desc:IsA("TextLabel") then
			local txt = desc.Text
			if txt and txt ~= "" then
				local parsed = parseValueText(txt)
				if parsed then
					return desc, txt, parsed
				end
			end
		end
	end
	return nil, nil, nil
end

local function readValueFromAttributes(inst)
	if not inst or type(inst.GetAttributes) ~= "function" then
		return nil
	end
	local attrs = inst:GetAttributes()
	for k, v in pairs(attrs) do
		local lk = tostring(k):lower()
		if lk:find("tier") or lk:find("exp") or lk:find("pow") or lk == "level" then
			if type(v) == "number" and v >= 1 and v <= 60 then
				return 2 ^ v
			end
		elseif lk:find("val") or lk:find("num") or lk:find("score") or lk:find("mass") or lk:find("amount") then
			if type(v) == "number" and v > 0 then
				return v
			elseif type(v) == "string" then
				local p = parseValueText(v)
				if p then
					return p
				end
			end
		end
	end
	return nil
end

local function readExactCubeValue(part, checkModelFallback)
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
		elseif math.abs(cached.sx - sx) < 0.02 then
			return cached.val
		end
	end

	local lbl, lastTxt, val = findNumericLabel(part)

	if not val and checkModelFallback and part.Parent and part.Parent.Name == "Snake" then
		for _, ch in ipairs(part.Parent:GetChildren()) do
			if ch:IsA("BillboardGui") or ch:IsA("SurfaceGui") then
				lbl, lastTxt, val = findNumericLabel(ch)
				if val then
					break
				end
			end
		end
	end

	if not val then
		val = readValueFromAttributes(part)
	end

	if not val then
		for _, ch in ipairs(part:GetChildren()) do
			if ch:IsA("NumberValue") or ch:IsA("IntValue") then
				local v = ch.Value
				local ln = ch.Name:lower()
				if v and v > 0 then
					if (ln:find("tier") or ln:find("exp") or ln:find("pow")) and v <= 60 then
						val = 2 ^ v
					else
						val = v
					end
					break
				end
			elseif ch:IsA("StringValue") then
				local p = parseValueText(ch.Value)
				if p then
					val = p
					break
				end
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
-- SETTINGS & STATE
-- =========================================================
local playOn, godOn, auraOn, auraR, godFarm = false, false, false, 60, false
local autoBoostOn, speedOn = false, false

local huntSnakes = true -- Hunt & cut edible bots and real players
local snipeBigTails = true -- Opportunistically bite safe tail segments of larger snakes
local alwaysBoostSmart = true -- Always boost on straightaways for max growth speed
local smartTurnBrake = true -- Release boost during sharp close-range turns so we NEVER orbit targets!
local snakeAggression = 7 -- 1..10 hunt preference for high-tier prey snakes
local sizePriority = 8 -- 1..10 prioritizes largest cubes/snakes over smaller ones
local fleeRadius = 95 -- Base surface-to-surface gap (studs) to trigger evasion (hard-capped against offscreen threats)
local scanRadius = 420 -- Max floor cube scan radius

local currentTarget = nil
local currentTargetIsSnake = false
local currentHeading = nil
local prevHeadPos = nil
local prevHeadT = 0
local mySpeed = 70
local targetDebugText = "Target: idle"

-- Flee state & hysteresis
local isFleeingState = false
local fleeLockUntil = 0
local lastFleeDir = nil

-- Anti-circle & unreachable-target tracking
local unreachableTargets = setmetatable({}, { __mode = "k" }) -- [part] = expireTime
local lockPart = nil
local lockIsSnake = false
local lockStartT = 0
local lockBestDist = 1e9
local lockLastProgressT = 0
local trailBuf = {}
local lastTrailT = 0
local antiCircleUntil = 0
local antiCircleDir = nil

-- Real-time sanitized velocity cache for enemy snake segments
local segVelCache = setmetatable({}, { __mode = "k" }) -- [part] = { x, z, vx, vz, t, samples }

-- Precomputed 24 compass unit directions (15-degree steps)
local RAYS_24 = {}
for i = 0, 23 do
	local a = (i / 24) * math.pi * 2
	RAYS_24[i + 1] = Vector3.new(math.cos(a), 0, math.sin(a))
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

local function isSegmentBlockedByWall(w, ax, az, bx, bz, half, stopEarly)
	if not w then
		return false
	end
	local dx, dz = bx - ax, bz - az
	local dist = math.sqrt(dx * dx + dz * dz)
	local maxCheck = math.min(dist - (stopEarly or 0), 210)
	if maxCheck <= 4 then
		return false
	end
	local ux, uz = dx / dist, dz / dist
	local step = 4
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

local function wallClearance(w, x, z, dir, half, maxDist)
	if not w then
		return maxDist
	end
	local step = math.max(5, half * 1.05)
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
-- SANITIZED VELOCITY TRACKER (Rejects spawn/teleport/stream spikes!)
-- =========================================================
local function updateSegmentVelocity(p, now)
	local pp = p.Position
	local px, pz = pp.X, pp.Z
	local vx, vz, samples = 0, 0, 1
	local prev = segVelCache[p]
	if prev then
		local dt = now - prev.t
		local jumpDist = math.sqrt((px - prev.x) ^ 2 + (pz - prev.z) ^ 2)
		if dt > 0.015 and dt < 0.45 and jumpDist <= 38 then
			local ivx = (px - prev.x) / dt
			local ivz = (pz - prev.z) / dt
			local spd = math.sqrt(ivx * ivx + ivz * ivz)
			if spd <= 155 then
				samples = math.min((prev.samples or 1) + 1, 10)
				if samples >= 2 then
					vx = prev.vx * 0.45 + ivx * 0.55
					vz = prev.vz * 0.45 + ivz * 0.55
				end
			else
				samples = 1
			end
		elseif dt <= 0.015 then
			vx, vz, samples = prev.vx, prev.vz, prev.samples or 1
		end
	end
	segVelCache[p] = { x = px, z = pz, vx = vx, vz = vz, t = now, samples = samples }
	-- Only expose trusted velocity after >= 2 clean consecutive frames
	if samples < 2 then
		return px, pz, 0, 0
	end
	return px, pz, vx, vz
end

-- =========================================================
-- REAL-TIME SNAKE CLASSIFIER (Tightened Flee Ceiling — Zero Offscreen False Flee!)
-- =========================================================
local function analyzeSnakes(me)
	local v = view()
	if not v then
		isFleeingState = false
		lastFleeDir = nil
		return {}, {}, {}, false, 1e9, 0
	end

	local now = os.clock()
	local mp = me.Position
	local mpX, mpZ = mp.X, mp.Z
	local mySize = me.Size.X
	local myHalf = mySize * 0.5
	local myExact = readExactCubeValue(me, true)

	local threatSizeFloor = mySize * 0.998
	local preySizeCeiling = mySize * 0.995
	local hardMaxTriggerGap = fleeRadius + 85 -- Never panic over threats > 180 studs away (at default 95)!
	local hardMaxConeGap = fleeRadius + 75

	local threatSnakes = {}
	local threatHeads = {}
	local preySnakes = {}

	local rawDanger = false
	local clearOfDanger = true
	local closestRealGap = 1e9
	local activeThreatCount = 0

	for _, c in ipairs(v:GetChildren()) do
		if c.Name == "Snake" and c ~= me.Parent then
			local headEntry = nil
			local headSize = -1
			local segs = {}

			for _, p in ipairs(c:GetChildren()) do
				if p:IsA("MeshPart") and p.Position.Y > -500 then
					local px, pz, vx, vz = updateSegmentVelocity(p, now)
					local pSize = p.Size.X
					local pHalf = pSize * 0.5
					local pExact = readExactCubeValue(p, false)

					local entry = {
						part = p,
						x = px,
						z = pz,
						vx = vx,
						vz = vz,
						spd = math.sqrt(vx * vx + vz * vz),
						sz = pSize,
						half = pHalf,
						exact = pExact,
						isThreat = false,
					}
					segs[#segs + 1] = entry
					if pSize > headSize then
						headSize = pSize
						headEntry = entry
					end
				end
			end

			if headEntry and #segs > 0 then
				if not headEntry.exact then
					headEntry.exact = readExactCubeValue(headEntry.part, true)
				end

				local threatBodySegs = {}
				local snakeHasThreat = false
				local snakeMinGap = 1e9

				for _, seg in ipairs(segs) do
					local isThreatSeg
					if myExact and seg.exact then
						isThreatSeg = seg.exact >= myExact
					else
						isThreatSeg = seg.sz >= threatSizeFloor
					end
					seg.isThreat = isThreatSeg

					if isThreatSeg then
						snakeHasThreat = true
						local isHead = (seg == headEntry)
						local dx, dz = mpX - seg.x, mpZ - seg.z
						local dist = math.sqrt(dx * dx + dz * dz)
						local gap = dist - (myHalf + seg.half)

						local lead = isHead and 0.55 or 0.20
						local fx, fz = seg.x + seg.vx * lead, seg.z + seg.vz * lead
						local fdx, fdz = mpX - fx, mpZ - fz
						local fGap = math.sqrt(fdx * fdx + fdz * fdz) - (myHalf + seg.half)

						local closingSpeed = 0
						if dist > 0.1 then
							closingSpeed = (seg.vx * (dx / dist)) + (seg.vz * (dz / dist))
						end

						local effGap = math.min(gap, fGap)
						seg.fx, seg.fz = fx, fz
						seg.gap = gap
						seg.effGap = effGap
						seg.closing = closingSpeed

						if gap < snakeMinGap then
							snakeMinGap = gap
						end
						if gap < closestRealGap then
							closestRealGap = gap
						end

						if isHead then
							local sizeRatio = seg.sz / math.max(mySize, 0.1)
							local giantBonus = sizeRatio > 1.08 and math.min(35, (sizeRatio - 1.0) * 70) or 0
							local closingBonus = math.clamp(closingSpeed * 0.50, 0, 55)
							local triggerGap = fleeRadius + giantBonus + closingBonus

							local inForwardCone = false
							if seg.spd > 20 and closingSpeed > 15 and gap <= hardMaxConeGap then
								local endX, endZ = seg.x + seg.vx * 1.35, seg.z + seg.vz * 1.35
								local coneDist, coneT = pointToSegDistXZ(seg.x, seg.z, endX, endZ, mpX, mpZ)
								if coneT > 0.02 and coneDist < (myHalf + seg.half + 48) then
									inForwardCone = true
								end
							end

							seg.triggerGap = math.min(triggerGap, hardMaxTriggerGap)
							seg.ux = seg.spd > 5 and (seg.vx / seg.spd) or 0
							seg.uz = seg.spd > 5 and (seg.vz / seg.spd) or 0
							threatHeads[#threatHeads + 1] = seg

							if gap <= hardMaxTriggerGap and (effGap < triggerGap or inForwardCone) then
								rawDanger = true
								clearOfDanger = false
								activeThreatCount = activeThreatCount + 1
							elseif gap <= hardMaxTriggerGap + 18 and (effGap < triggerGap + 18 or inForwardCone) then
								clearOfDanger = false
							end
						else
							local bodyTrigger = math.min(fleeRadius * 0.58, 72) + math.clamp(closingSpeed * 0.25, 0, 20)
							threatBodySegs[#threatBodySegs + 1] = seg
							if gap <= 95 and effGap < bodyTrigger then
								rawDanger = true
								clearOfDanger = false
							elseif gap <= 112 and effGap < bodyTrigger + 16 then
								clearOfDanger = false
							end
						end
					end
				end

				if snakeHasThreat then
					threatSnakes[#threatSnakes + 1] = {
						head = headEntry.isThreat and headEntry or nil,
						bodySegs = threatBodySegs,
						minGap = snakeMinGap,
					}
				end

				local snakeIsPrey
				if myExact and headEntry.exact then
					snakeIsPrey = headEntry.exact < myExact
				else
					snakeIsPrey = headSize < preySizeCeiling
				end

				preySnakes[#preySnakes + 1] = {
					model = c,
					head = headEntry.part,
					headSize = headSize,
					headExact = headEntry.exact,
					fullPrey = snakeIsPrey,
					segs = segs,
				}
			end
		end
	end

	-- Instant cancel if no real threat is within hardMaxTriggerGap + 20 (fixes gap=561 ghost juking!)
	if closestRealGap > hardMaxTriggerGap + 20 then
		isFleeingState = false
		lastFleeDir = nil
		fleeLockUntil = 0
	elseif rawDanger then
		isFleeingState = true
		fleeLockUntil = math.max(fleeLockUntil, now + 0.30)
	elseif isFleeingState and clearOfDanger and now >= fleeLockUntil then
		isFleeingState = false
		lastFleeDir = nil
	end

	return threatSnakes, threatHeads, preySnakes, isFleeingState, closestRealGap, activeThreatCount
end

-- =========================================================
-- 24-RAY PRO JUKE & OPEN-SPACE STEERING
-- =========================================================
local function pickBestSafeDir(me, preferredDir, threatSnakes, threatHeads, fleeing)
	local w = genv.MERGE_WORLD
	local mp = me.Position
	local mpX, mpZ = mp.X, mp.Z
	local myHalf = me.Size.X * 0.5 + 1.5
	local lookDist = fleeing and 90 or 54

	local bestDir = preferredDir or currentHeading or RAYS_24[1]
	local bestScore = -1e18

	local clearances = {}
	for i = 1, 24 do
		clearances[i] = wallClearance(w, mpX, mpZ, RAYS_24[i], myHalf, lookDist)
	end

	for i = 1, 24 do
		local ray = RAYS_24[i]
		local clearD = clearances[i]
		local leftClear = clearances[((i - 3) % 24) + 1]
		local rightClear = clearances[((i + 1) % 24) + 1]
		local openSpace = (clearD + leftClear * 0.5 + rightClear * 0.5) * 0.5

		local score = 0
		if clearD < 16 then
			score = score - 9000 + clearD * 100
		elseif clearD < lookDist then
			score = score - (lookDist - clearD) * 32
		else
			score = score + 220
		end
		score = score + openSpace * (fleeing and 4.5 or 1.5)

		local speedEst = math.max(mySpeed, 65)
		local d1 = math.min(clearD, speedEst * 0.26, fleeing and 26 or 20)
		local d2 = math.min(clearD, speedEst * 0.64, fleeing and 62 or 42)
		local s1x, s1z = mpX + ray.X * d1, mpZ + ray.Z * d1
		local s2x, s2z = mpX + ray.X * d2, mpZ + ray.Z * d2

		-- 1. Threat heads: forward kill-corridor avoidance + perpendicular juke!
		for _, th in ipairs(threatHeads) do
			if th.gap < fleeRadius + 130 then
				local h1x, h1z = th.x + th.vx * 0.26, th.z + th.vz * 0.26
				local h2x, h2z = th.x + th.vx * 0.64, th.z + th.vz * 0.64
				local endx, endz = th.x + th.vx * 1.50, th.z + th.vz * 1.50

				local gNow = math.sqrt((s1x - th.x) ^ 2 + (s1z - th.z) ^ 2) - (myHalf + th.half)
				local gT1 = math.sqrt((s1x - h1x) ^ 2 + (s1z - h1z) ^ 2) - (myHalf + th.half)
				local gT2 = math.sqrt((s2x - h2x) ^ 2 + (s2z - h2z) ^ 2) - (myHalf + th.half)
				local minHeadGap = math.min(gNow, gT1, gT2)

				score = score + math.min(minHeadGap, 180) * (fleeing and 15 or 7)
				if minHeadGap < fleeRadius + 25 then
					score = score - (fleeRadius + 25 - minHeadGap) * (fleeing and 26 or 16)
				end

				if th.spd > 18 then
					local corridorW = myHalf + th.half + 50
					local ld2, lt2 = pointToSegDistXZ(th.x, th.z, endx, endz, s2x, s2z)
					if lt2 > 0.02 and ld2 < corridorW then
						score = score - (corridorW - ld2) * (fleeing and 38 or 24)
					end
					local ld1, lt1 = pointToSegDistXZ(th.x, th.z, endx, endz, s1x, s1z)
					if lt1 > 0.02 and ld1 < corridorW then
						score = score - (corridorW - ld1) * (fleeing and 26 or 16)
					end

					if fleeing then
						local toMeX, toMeZ = mpX - th.x, mpZ - th.z
						local toMeD = math.sqrt(toMeX * toMeX + toMeZ * toMeZ)
						if toMeD > 0.1 then
							local toMeUX, toMeUZ = toMeX / toMeD, toMeZ / toMeD
							local closingDot = toMeUX * th.ux + toMeUZ * th.uz
							if closingDot > 0.30 then
								local perp = math.abs(ray.X * th.uz - ray.Z * th.ux)
								local awayDot = ray.X * toMeUX + ray.Z * toMeUZ
								if awayDot > -0.20 then
									score = score + perp * 480
								else
									score = score - 1200
								end
							end
						end
					end
				end
			end
		end

		-- 2. Per-snake MINIMUM threat body avoidance (never summed across 15 segments)
		for _, sn in ipairs(threatSnakes) do
			if sn.minGap < fleeRadius + 80 and #sn.bodySegs > 0 then
				local minBodyGap = 1e9
				for _, b in ipairs(sn.bodySegs) do
					local g1 = math.sqrt((s1x - b.x) ^ 2 + (s1z - b.z) ^ 2) - (myHalf + b.half)
					local g2 = math.sqrt((s2x - b.x) ^ 2 + (s2z - b.z) ^ 2) - (myHalf + b.half)
					local g = math.min(g1, g2)
					if g < minBodyGap then
						minBodyGap = g
					end
				end
				if minBodyGap < 46 then
					score = score - (46 - minBodyGap) * 48
				end
			end
		end

		if fleeing and lastFleeDir then
			local fDot = ray.X * lastFleeDir.X + ray.Z * lastFleeDir.Z
			score = score + fDot * 160
		elseif currentHeading then
			local hDot = ray.X * currentHeading.X + ray.Z * currentHeading.Z
			score = score + hDot * (fleeing and 55 or 45)
		end

		if preferredDir and not fleeing then
			local pDot = ray.X * preferredDir.X + ray.Z * preferredDir.Z
			score = score + pDot * 680
		end

		if score > bestScore then
			bestScore = score
			bestDir = ray
		end
	end

	if fleeing then
		lastFleeDir = bestDir
	end

	return bestDir
end

local function pointInThreatZone(x, z, myHalf, extraMargin, threatSnakes, threatHeads)
	for _, th in ipairs(threatHeads) do
		local margin = (th.triggerGap or fleeRadius) + th.half + extraMargin
		local mSq = margin * margin
		local dx1, dz1 = x - th.x, z - th.z
		if (dx1 * dx1 + dz1 * dz1) < mSq then
			return true
		end
		local dx2, dz2 = x - th.fx, z - th.fz
		if (dx2 * dx2 + dz2 * dz2) < mSq then
			return true
		end
		if th.spd > 20 then
			local endX, endZ = th.x + th.vx * 1.4, th.z + th.vz * 1.4
			local coneD, coneT = pointToSegDistXZ(th.x, th.z, endX, endZ, x, z)
			if coneT > 0.02 and coneD < (myHalf + th.half + 50 + extraMargin * 0.4) then
				return true
			end
		end
	end
	for _, sn in ipairs(threatSnakes) do
		if sn.minGap < fleeRadius + 160 then
			for _, b in ipairs(sn.bodySegs) do
				local bm = 40 + myHalf + b.half + extraMargin * 0.3
				local bdx, bdz = x - b.x, z - b.z
				if (bdx * bdx + bdz * bdz) < (bm * bm) then
					return true
				end
			end
		end
	end
	return false
end

local function segmentBlockedByThreat(mpX, mpZ, tx, tz, myHalf, threatSnakes, threatHeads)
	for _, th in ipairs(threatHeads) do
		if th.gap < fleeRadius + 180 then
			local margin = 46 + myHalf + th.half
			local d1, t1 = pointToSegDistXZ(mpX, mpZ, tx, tz, th.x, th.z)
			if t1 > 0.03 and d1 < margin then
				return true
			end
			local d2, t2 = pointToSegDistXZ(mpX, mpZ, tx, tz, th.fx, th.fz)
			if t2 > 0.03 and d2 < margin then
				return true
			end
			if th.spd > 20 then
				local mx, mz = th.x + th.vx * 0.9, th.z + th.vz * 0.9
				local d3, t3 = pointToSegDistXZ(mpX, mpZ, tx, tz, mx, mz)
				if t3 > 0.03 and d3 < margin + 12 then
					return true
				end
			end
		end
	end
	for _, sn in ipairs(threatSnakes) do
		if sn.minGap < fleeRadius + 130 then
			for _, b in ipairs(sn.bodySegs) do
				local margin = 32 + myHalf + b.half
				local db, tb = pointToSegDistXZ(mpX, mpZ, tx, tz, b.x, b.z)
				if tb > 0.03 and db < margin then
					return true
				end
			end
		end
	end
	return false
end

-- Close-range direct ram (zero overshoot!) + mid-range wall-safe lead intercept
local function computeInterceptXZ(w, mpX, mpZ, myHalf, sx, sz, vx, vz, dist)
	-- Inside 28 studs, aim DIRECTLY at the prey head center so we don't overshoot sharp turns!
	if dist <= 28 then
		return sx, sz
	end
	local speed = math.max(mySpeed, 60)
	local maxLead = math.clamp(((dist - 24) / speed) * 0.72, 0, 0.50)
	if not w then
		return sx + vx * maxLead, sz + vz * maxLead
	end
	for _, frac in ipairs({ 1.0, 0.55, 0.25, 0.0 }) do
		local lt = maxLead * frac
		local ix = sx + vx * lt
		local iz = sz + vz * lt
		if not isPointBlocked(w, ix, iz, myHalf) and not isSegmentBlockedByWall(w, mpX, mpZ, ix, iz, myHalf, myHalf * 0.5) then
			return ix, iz
		end
	end
	return sx, sz
end

-- =========================================================
-- FAST-GROWTH TARGETER (Anti-Hopping + Intercept Feasibility + Loot Vacuum)
-- =========================================================
local function scanTargets(me, radius, safe, threatSnakes, threatHeads, preySnakes)
	local v = view()
	if not v then
		return nil, nil, false, false, "Target: no view"
	end

	local now = os.clock()
	local w = genv.MERGE_WORLD
	local mp = me.Position
	local mpX, mpZ, mpY = mp.X, mp.Z, mp.Y
	local mySize = me.Size.X
	local myHalf = mySize * 0.5 + 1.2
	local myExact = readExactCubeValue(me, true)
	local maxEdibleCubeSize = mySize * 1.001
	local snakeSearchRadius = math.min(math.max(radius, 340), 420)

	local cands = {}
	local exactCount = 0
	local minSz = 1e9

	local function recordMinSz(sz)
		if sz < minSz then
			minSz = sz
		end
	end

	-- 1. Edible floor / kill-loot / landed meteor cubes
	local function addFloorCubes(searchRad)
		for _, c in ipairs(v:GetChildren()) do
			if c.Name == "Cube" and c:IsA("BasePart") then
				local banUntil = unreachableTargets[c]
				if banUntil and now < banUntil then
					continue
				end

				local cp = c.Position
				if cp.Y > -500 and cp.Y <= mpY + 16 and c.Size.X <= maxEdibleCubeSize then
					local dx, dz = cp.X - mpX, cp.Z - mpZ
					local d = math.sqrt(dx * dx + dz * dz)
					if d < searchRad then
						if not (safe and #threatHeads > 0 and pointInThreatZone(cp.X, cp.Z, myHalf, 10, threatSnakes, threatHeads)) then
							local ex = readExactCubeValue(c, false)
							if ex then
								exactCount = exactCount + 1
							end
							local sz = c.Size.X
							recordMinSz(sz)
							cands[#cands + 1] = {
								kind = "cube",
								part = c,
								x = cp.X,
								z = cp.Z,
								aimX = cp.X,
								aimZ = cp.Z,
								d = d,
								sz = sz,
								exact = ex,
								segCount = 1,
								isHighTierPrey = false,
								recedingSpeed = 0,
								ux = d > 0.01 and (dx / d) or 0,
								uz = d > 0.01 and (dz / d) or 0,
							}
						end
					end
				end
			end
		end
	end

	addFloorCubes(radius)

	-- 2. Edible prey snakes (bots & real players) + safe tail sniping
	if huntSnakes and preySnakes then
		for _, sn in ipairs(preySnakes) do
			if sn.fullPrey then
				local headSeg = nil
				local totalExact = 0
				local allHaveExact = true
				local extraSegSizes = {}

				for _, seg in ipairs(sn.segs) do
					recordMinSz(seg.sz)
					if seg.exact then
						totalExact = totalExact + seg.exact
					else
						allHaveExact = false
					end
					if seg.part == sn.head then
						headSeg = seg
					else
						extraSegSizes[#extraSegSizes + 1] = seg.sz
					end
				end

				local highTierPrey = false
				if myExact and sn.headExact then
					highTierPrey = sn.headExact >= (myExact / 32)
				else
					highTierPrey = sn.headSize >= (mySize * 0.56)
				end

				if headSeg then
					local banUntil = unreachableTargets[headSeg.part]
					if not (banUntil and now < banUntil) then
						local dx, dz = headSeg.x - mpX, headSeg.z - mpZ
						local d = math.sqrt(dx * dx + dz * dz)
						local maxD = highTierPrey and snakeSearchRadius or math.min(radius, 115)
						if d < maxD then
							local aimX, aimZ = computeInterceptXZ(w, mpX, mpZ, myHalf, headSeg.x, headSeg.z, headSeg.vx, headSeg.vz, d)
							if not (safe and #threatHeads > 0 and (
								pointInThreatZone(headSeg.x, headSeg.z, myHalf, 8, threatSnakes, threatHeads)
								or pointInThreatZone(aimX, aimZ, myHalf, 8, threatSnakes, threatHeads)
							)) then
								if allHaveExact and totalExact > 0 then
									exactCount = exactCount + 1
								end
								local ux = d > 0.01 and (dx / d) or 0
								local uz = d > 0.01 and (dz / d) or 0
								-- Positive = snake running AWAY from us; negative = snake moving TOWARD us
								local recedingSpeed = (headSeg.vx * ux) + (headSeg.vz * uz)
								local adx, adz = aimX - mpX, aimZ - mpZ
								local ad = math.sqrt(adx * adx + adz * adz)
								cands[#cands + 1] = {
									kind = "snake_head",
									part = headSeg.part,
									x = headSeg.x,
									z = headSeg.z,
									aimX = aimX,
									aimZ = aimZ,
									d = d,
									sz = headSeg.sz,
									exact = allHaveExact and totalExact or headSeg.exact,
									extraSegSizes = extraSegSizes,
									segCount = #sn.segs,
									isHighTierPrey = highTierPrey,
									recedingSpeed = recedingSpeed,
									ux = ad > 0.01 and (adx / ad) or ux,
									uz = ad > 0.01 and (adz / ad) or uz,
								}
							end
						end
					end
				end

				if highTierPrey then
					for _, seg in ipairs(sn.segs) do
						if seg.part ~= sn.head and seg.sz >= sn.headSize * 0.78 then
							local banUntil = unreachableTargets[seg.part]
							if not (banUntil and now < banUntil) then
								local dx, dz = seg.x - mpX, seg.z - mpZ
								local d = math.sqrt(dx * dx + dz * dz)
								if d < 120 then
									if not (safe and #threatHeads > 0 and pointInThreatZone(seg.x, seg.z, myHalf, 12, threatSnakes, threatHeads)) then
										local ux = d > 0.01 and (dx / d) or 0
										local uz = d > 0.01 and (dz / d) or 0
										cands[#cands + 1] = {
											kind = "snake_body",
											part = seg.part,
											x = seg.x,
											z = seg.z,
											aimX = seg.x,
											aimZ = seg.z,
											d = d,
											sz = seg.sz,
											exact = seg.exact,
											segCount = 1,
											isHighTierPrey = true,
											recedingSpeed = (seg.vx * ux) + (seg.vz * uz),
											ux = ux,
											uz = uz,
										}
									end
								end
							end
						end
					end
				end
			elseif snipeBigTails then
				for _, seg in ipairs(sn.segs) do
					if not seg.isThreat and seg.sz < mySize * 0.992 and seg.sz >= mySize * 0.62 then
						local banUntil = unreachableTargets[seg.part]
						if not (banUntil and now < banUntil) then
							local dx, dz = seg.x - mpX, seg.z - mpZ
							local d = math.sqrt(dx * dx + dz * dz)
							if d < 200 then
								if not pointInThreatZone(seg.x, seg.z, myHalf, 36, threatSnakes, threatHeads) then
									recordMinSz(seg.sz)
									local ux = d > 0.01 and (dx / d) or 0
									local uz = d > 0.01 and (dz / d) or 0
									cands[#cands + 1] = {
										kind = "tail_snipe",
										part = seg.part,
										x = seg.x,
										z = seg.z,
										aimX = seg.x,
										aimZ = seg.z,
										d = d,
										sz = seg.sz,
										exact = seg.exact,
										segCount = 1,
										isHighTierPrey = true,
										recedingSpeed = (seg.vx * ux) + (seg.vz * uz),
										ux = ux,
										uz = uz,
									}
								end
							end
						end
					end
				end
			end
		end
	end

	if #cands == 0 and radius < 1e8 then
		addFloorCubes(1e9)
	end

	if #cands == 0 then
		currentTarget = nil
		currentTargetIsSnake = false
		return nil, nil, false, false, "Target: none safe"
	end

	local useExact = exactCount >= math.max(1, math.floor(#cands * 0.40))
	local alpha = 0.65 + sizePriority * 0.08
	local beta = 2.00 + sizePriority * 0.45
	-- Balanced snake multiplier (at aggression 7 -> 2.41x + chain value) so we never abandon a cube right in front of us for a snake 250 studs away
	local highSnakeMult = 1.15 + snakeAggression * 0.18
	local turnCost = 14 + mySize * 1.4
	local hx = currentHeading and currentHeading.X or 0
	local hz = currentHeading and currentHeading.Z or 0
	local hasHeading = currentHeading ~= nil

	local function sizeToWeight(sz)
		local exp = math.min(58, math.max(0, sz - minSz) * beta)
		return 2 ^ exp
	end

	local maxWeight = 0
	for _, item in ipairs(cands) do
		local wgt
		if useExact and item.exact then
			wgt = item.exact ^ alpha
		else
			wgt = sizeToWeight(item.sz)
			if item.extraSegSizes then
				for _, esz in ipairs(item.extraSegSizes) do
					wgt = wgt + sizeToWeight(esz) * 0.75
				end
			end
		end

		if item.kind == "snake_head" then
			wgt = wgt * (item.isHighTierPrey and highSnakeMult or 0.65)
		elseif item.kind == "snake_body" then
			wgt = wgt * (1.1 + snakeAggression * 0.10)
		elseif item.kind == "tail_snipe" then
			wgt = wgt * (1.05 + snakeAggression * 0.08)
		end

		item.weight = wgt
		if wgt > maxWeight then
			maxWeight = wgt
		end

		local dot = hasHeading and (item.ux * hx + item.uz * hz) or 0.5
		local turnPen = (1 - dot) * turnCost
		if item.kind == "cube" and hasHeading and item.d < (mySize * 2.2 + 12) and dot < 0.20 then
			turnPen = turnPen + 65
		end

		-- Intercept feasibility penalty: heavily penalize chasing distant snakes that are fleeing AWAY from us!
		local chasePen = 0
		if item.kind ~= "cube" then
			if item.d > 90 and item.recedingSpeed > 20 then
				chasePen = item.recedingSpeed * 2.6
			elseif item.recedingSpeed < -15 and item.d < 220 then
				-- Bonus for snakes heading toward/across us (easy fast cut!)
				turnPen = turnPen * 0.65
			end
		end

		item.effD = item.d + turnPen + chasePen + 8
		item.baseScore = item.weight / item.effD
	end

	table.sort(cands, function(a, b)
		return a.baseScore > b.baseScore
	end)

	local topK = math.min(#cands, 36)
	local corridorLimit = math.min(#cands, 95)
	local sweepWidthBase = mySize * 0.85 + 3.5

	local bestItem = nil
	local bestScore = -1
	local wallSkipped = 0

	for i = 1, topK do
		local A = cands[i]

		if w and isSegmentBlockedByWall(w, mpX, mpZ, A.aimX, A.aimZ, myHalf, A.sz * 0.25) then
			wallSkipped = wallSkipped + 1
			continue
		end

		if safe and (#threatHeads > 0 or #threatSnakes > 0) and segmentBlockedByThreat(mpX, mpZ, A.aimX, A.aimZ, myHalf, threatSnakes, threatHeads) then
			continue
		end

		local corridorVal = 0
		local clusterVal = 0
		for j = 1, corridorLimit do
			if j ~= i then
				local B = cands[j]
				if B.d < A.d then
					local perp, t = pointToSegDistXZ(mpX, mpZ, A.aimX, A.aimZ, B.x, B.z)
					if t > 0.05 and t < 0.95 and perp <= (sweepWidthBase + B.sz * 0.45) then
						corridorVal = corridorVal + B.weight * 0.80
					end
				end
				if B.kind == "cube" then
					local cdx, cdz = B.x - A.aimX, B.z - A.aimZ
					if (cdx * cdx + cdz * cdz) < (65 * 65) then
						clusterVal = clusterVal + B.weight * 0.35
					end
				end
			end
		end

		local totalVal1 = A.weight + corridorVal + clusterVal
		local score = totalVal1 / A.effD

		for j = 1, topK do
			if j ~= i then
				local C = cands[j]
				local dx, dz = C.x - A.aimX, C.z - A.aimZ
				local dAC = math.sqrt(dx * dx + dz * dz)
				if dAC > 0.5 and dAC < 145 then
					if not (w and isSegmentBlockedByWall(w, A.aimX, A.aimZ, C.x, C.z, myHalf, C.sz * 0.25)) then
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

		-- Distance-aware commit hysteresis: NEVER abandon a cube/snake right in front of your nose!
		if A.part == currentTarget then
			if A.d < 45 then
				score = score * 2.25
			elseif A.d < 90 then
				score = score * 1.65
			else
				score = score * 1.30
			end
		end

		if score > bestScore then
			bestScore = score
			bestItem = A
		end
	end

	if not bestItem then
		currentTarget = nil
		currentTargetIsSnake = false
		return nil, nil, false, false, ("Cruising open (skipped %d wall/threat)"):format(wallSkipped)
	end

	local isSnake = bestItem.kind ~= "cube"
	currentTarget = bestItem.part
	currentTargetIsSnake = isSnake

	local targetIsBig = isSnake or ((bestItem.weight >= maxWeight * 0.28) and (bestItem.sz >= mySize * 0.55))
	local valLabel = (useExact and bestItem.exact) and formatShort(bestItem.exact) or ("sz " .. ("%.1f"):format(bestItem.sz))
	local prefix
	if bestItem.kind == "snake_head" then
		prefix = ("HUNT (%d segs)"):format(bestItem.segCount)
	elseif bestItem.kind == "snake_body" then
		prefix = "CUT BODY"
	elseif bestItem.kind == "tail_snipe" then
		prefix = "SNIPE TAIL"
	else
		prefix = "Cube"
	end
	local label = ("%s: %s (d=%d, %s)"):format(prefix, valLabel, math.floor(bestItem.d), useExact and "exact" or "size")
	local aimPos = Vector3.new(bestItem.aimX, mpY, bestItem.aimZ)

	return bestItem.part, aimPos, targetIsBig, isSnake, label
end

local targetCache = { t = 0 }
local function cachedTargetScan(me, radius, safe, threatSnakes, threatHeads, preySnakes)
	local now = os.clock()
	local ttl = currentTargetIsSnake and 0.05 or 0.09
	if
		targetCache.me ~= me
		or targetCache.safe ~= safe
		or targetCache.radius ~= radius
		or (targetCache.part and (not targetCache.part.Parent or (unreachableTargets[targetCache.part] and now < unreachableTargets[targetCache.part])))
		or now - targetCache.t > ttl
	then
		local part, aimPos, big, isSnake, lbl = scanTargets(me, radius, safe, threatSnakes, threatHeads, preySnakes)
		targetCache = {
			t = now,
			me = me,
			safe = safe,
			radius = radius,
			part = part,
			aimPos = aimPos,
			big = big,
			isSnake = isSnake,
			lbl = lbl,
		}
	end
	return targetCache.part, targetCache.aimPos, targetCache.big, targetCache.isSnake, targetCache.lbl
end

-- =========================================================
-- FAST ANTI-CIRCLE & STALLED-CHASE WATCHDOG
-- =========================================================
local function updateCircleAndTargetWatchdog(me, target, isSnake, threatSnakes, threatHeads)
	local now = os.clock()
	local mp = me.Position

	if target and target.Parent then
		local dist = flat(target.Position - mp).Magnitude
		if target ~= lockPart then
			lockPart = target
			lockIsSnake = isSnake
			lockStartT = now
			lockBestDist = dist
			lockLastProgressT = now
		else
			-- Drop uncatchable chases quickly (1.5s without closing distance!) instead of wasting 7 seconds
			local stallLimit = lockIsSnake and 1.6 or 1.5
			local totalLimit = lockIsSnake and 4.2 or 3.6
			if dist < lockBestDist - 3.5 then
				lockBestDist = dist
				lockLastProgressT = now
			elseif (now - lockLastProgressT > stallLimit) or (now - lockStartT > totalLimit) then
				unreachableTargets[target] = now + (lockIsSnake and 5 or 10)
				currentTarget = nil
				currentTargetIsSnake = false
				lockPart = nil
				targetCache.t = 0
				return true
			end
		end
	else
		lockPart = nil
	end

	-- Tighter orbit detector (1.8s window) so circling never lasts more than 1 turn
	if now - lastTrailT >= 0.18 then
		lastTrailT = now
		trailBuf[#trailBuf + 1] = { x = mp.X, z = mp.Z, t = now }
		while #trailBuf > 0 and (now - trailBuf[1].t) > 1.8 do
			table.remove(trailBuf, 1)
		end
		if #trailBuf >= 8 then
			local pathLen = 0
			for i = 2, #trailBuf do
				local dx = trailBuf[i].x - trailBuf[i - 1].x
				local dz = trailBuf[i].z - trailBuf[i - 1].z
				pathLen = pathLen + math.sqrt(dx * dx + dz * dz)
			end
			local first, last = trailBuf[1], trailBuf[#trailBuf]
			local netDisp = math.sqrt((last.x - first.x) ^ 2 + (last.z - first.z) ^ 2)
			if (pathLen > 22 and netDisp < 16) or (pathLen < 3.5) then
				if target then
					unreachableTargets[target] = now + 8
				end
				currentTarget = nil
				currentTargetIsSnake = false
				lockPart = nil
				targetCache.t = 0
				trailBuf = {}
				antiCircleDir = pickBestSafeDir(me, nil, threatSnakes, threatHeads, false)
				antiCircleUntil = now + 0.9
				return true
			end
		end
	end

	return false
end

local Window = SN:CreateWindow({
	Title = "Merge.io",
	Subtitle = "Custom Build v7.0",
	Theme = Blue,
	Size = UDim2.fromOffset(500, 470),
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
		isFleeingState = false
		lastFleeDir = nil
		return
	end

	local now = os.clock()
	local mp = me.Position
	local mySize = me.Size.X

	if prevHeadPos then
		local dt = now - prevHeadT
		local delta = flat(mp - prevHeadPos)
		local mag = delta.Magnitude
		if mag > 0.2 then
			currentHeading = delta.Unit
		end
		if dt > 0.015 and dt < 0.5 and mag > 0.05 then
			local spd = math.clamp(mag / dt, 25, 180)
			mySpeed = mySpeed * 0.7 + spd * 0.3
		end
	end
	prevHeadPos = mp
	prevHeadT = now

	-- 1. REAL-TIME snake analysis EVERY Heartbeat
	local threatSnakes, threatHeads, preySnakes, inDanger, closestGap, threatCount = analyzeSnakes(me)

	local dir = nil
	local wantBoost = autoBoostOn or speedOn
	local brakingForTurn = false

	if (godOn or godFarm) and inDanger then
		antiCircleUntil = 0
		dir = pickBestSafeDir(me, nil, threatSnakes, threatHeads, true)
		if godFarm then
			genv.MERGE_INF = true
			wantBoost = true
		end
		targetDebugText = ("JUKING (%d threat%s, gap=%d)"):format(
			math.max(1, threatCount),
			threatCount == 1 and "" or "s",
			math.floor(closestGap)
		)
	elseif now < antiCircleUntil and antiCircleDir then
		dir = pickBestSafeDir(me, antiCircleDir, threatSnakes, threatHeads, false)
		if godFarm and alwaysBoostSmart then
			wantBoost = true
		end
		targetDebugText = "Breaking circle (open area)"
	else
		if playOn or godFarm then
			local target, aimPos, targetIsBig, isSnake, lbl =
				cachedTargetScan(me, scanRadius, godFarm, threatSnakes, threatHeads, preySnakes)
			if updateCircleAndTargetWatchdog(me, target, isSnake, threatSnakes, threatHeads) then
				dir = antiCircleDir or pickBestSafeDir(me, nil, threatSnakes, threatHeads, false)
				lbl = "Switching target"
			elseif target and target.Parent then
				local tp = target.Position
				local liveDist = flat(tp - mp).Magnitude
				local steerPoint = aimPos or tp

				if isSnake then
					local vel = segVelCache[target]
					if vel and (vel.samples or 0) >= 2 then
						local ix, iz = computeInterceptXZ(genv.MERGE_WORLD, mp.X, mp.Z, mySize * 0.5 + 1.2, tp.X, tp.Z, vel.vx, vel.vz, liveDist)
						steerPoint = Vector3.new(ix, mp.Y, iz)
					else
						steerPoint = tp
					end
				end

				local rawDir = dirTo(mp, steerPoint)
				if rawDir then
					local w = genv.MERGE_WORLD
					local myHalf = mySize * 0.5 + 1.5
					if isPointBlocked(w, mp.X + rawDir.X * 14, mp.Z + rawDir.Z * 14, myHalf)
						or isPointBlocked(w, mp.X + rawDir.X * 28, mp.Z + rawDir.Z * 28, myHalf)
					then
						dir = pickBestSafeDir(me, rawDir, threatSnakes, threatHeads, false)
					else
						dir = rawDir
					end
				end

				if godFarm then
					local baseBoost = wantBoost or alwaysBoostSmart or targetIsBig or isSnake
					-- SMART TURN-BRAKING: release boost during tight close-range turns so we cut our turn radius in HALF
					-- and snap directly onto dodging prey heads / cubes instead of orbiting them!
					if baseBoost and smartTurnBrake and not autoBoostOn and not speedOn and dir and currentHeading then
						local alignDot = currentHeading.X * dir.X + currentHeading.Z * dir.Z
						local brakeRange = 70 + mySize * 2.5
						local closeRange = 26 + mySize * 1.5
						if (liveDist < brakeRange and alignDot < 0.84) or (liveDist < closeRange and alignDot < 0.90) then
							baseBoost = false
							brakingForTurn = true
						end
					end
					wantBoost = baseBoost
				end
			else
				dir = pickBestSafeDir(me, currentHeading, threatSnakes, threatHeads, false)
				if godFarm and alwaysBoostSmart then
					wantBoost = true
				end
			end
			targetDebugText = brakingForTurn and (lbl .. " [TURN]") or lbl
		elseif auraOn then
			local t2, aim2, _, _, lbl2 = cachedTargetScan(me, auraR, false, threatSnakes, threatHeads, preySnakes)
			if t2 and t2.Parent then
				dir = pickBestSafeDir(me, dirTo(mp, aim2 or t2.Position), threatSnakes, threatHeads, false)
			end
			targetDebugText = lbl2
		end
	end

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
	Name = "Hunt snakes (bots & real players)",
	Default = true,
	Callback = function(on)
		huntSnakes = on
	end,
})
m3:CreateToggle({
	Name = "Snipe bigger snakes' tails (safe only)",
	Default = true,
	Callback = function(on)
		snipeBigTails = on
	end,
})
m3:CreateToggle({
	Name = "Always boost in Smart auto play (fastest growth)",
	Default = true,
	Callback = function(on)
		alwaysBoostSmart = on
	end,
})
m3:CreateToggle({
	Name = "Smart turn-braking (tight turns, stops orbiting)",
	Default = true,
	Callback = function(on)
		smartTurnBrake = on
	end,
})
m3:CreateSlider({
	Name = "Snake hunt priority (1=cubes, 10=hunt snakes)",
	Min = 1,
	Max = 10,
	Default = 7,
	Step = 1,
	Callback = function(n)
		snakeAggression = n
	end,
})
m3:CreateSlider({
	Name = "Big cube priority (1=nearest, 10=largest)",
	Min = 1,
	Max = 10,
	Default = 8,
	Step = 1,
	Callback = function(n)
		sizePriority = n
	end,
})
m3:CreateSlider({
	Name = "Flee distance (studs from bigger snakes)",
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
	Min = 100,
	Max = 800,
	Default = 420,
	Step = 25,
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
	Name = "Cube threat ESP (red = bigger/equal, green = prey)",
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
								h.FillColor = p.Size.X >= me.Size.X * 0.998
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
	currentTarget, currentTargetIsSnake, currentHeading, prevHeadPos = nil, false, nil, nil
	isFleeingState, lastFleeDir, fleeLockUntil = false, nil, 0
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

SN:Notify({ Title = "Merge.io", Content = "Custom build v7.0 loaded", Duration = 3 })
