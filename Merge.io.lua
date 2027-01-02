-- Merge.io — Standalone Merged Script (v14.0 — Fastest Tangent Path + Zero-Spin Pickups + Dice>RareGifts + Smart #1 King Strategy)
-- Replaces Skyline Network Loader + Loader Core + Merge.io.lua
-- Load via: loadstring(game:HttpGet("https://raw.githubusercontent.com/AdaptCharm/lua/main/Merge.io.lua?t=" .. os.time()))()

local CONFIG = {
	GAME_ID = 10780713236, -- Merge.io Universe/GameId
	ENFORCE_GAME_ID = true,
	UI_LIB_URL = "https://gitlab.com/skyline-network-team/skyline-network/-/raw/main/Skyline%20Network/Skyline%20Network%20UI.luau?ref_type=heads",
	SCRIPT_VERSION = "14.0",
	LOG_FOLDER = "MergeIO_Logs",
	LOG_FILE = "MergeIO_Logs/rounds.json",
	MAX_STORED_ROUNDS = 50,
	REPLAY_BUFFER_LEN = 40, -- 40 samples @ 0.25s = last 10 seconds before death
	SERVER_LATENCY_LEAD = 0.18, -- Compensates ~22-26 stud client-server interpolation offset seen in telemetry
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

local function wrapAngle(a)
	return ((a + math.pi) % (math.pi * 2)) - math.pi
end

local function round1(n)
	if type(n) ~= "number" or n ~= n or n == math.huge or n == -math.huge then
		return 0
	end
	return math.floor(n * 10 + 0.5) / 10
end

local function round2(n)
	if type(n) ~= "number" or n ~= n or n == math.huge or n == -math.huge then
		return 0
	end
	return math.floor(n * 100 + 0.5) / 100
end

-- =========================================================
-- CUBE / SNAKE VALUE EXTRACTION (Up to Nonillion)
-- =========================================================
local SUFFIX = {
	k = 1e3,
	m = 1e6,
	b = 1e9,
	t = 1e12,
	q = 1e15,
	qa = 1e15,
	qi = 1e18,
	sx = 1e21,
	sp = 1e24,
	oc = 1e27,
	no = 1e30,
	dc = 1e33,
	ud = 1e36,
	dd = 1e39,
}
local valCache = setmetatable({}, { __mode = "k" })

local function parseValueText(str)
	if type(str) ~= "string" or str == "" then
		return nil
	end
	local clean = str:gsub("<[^>]+>", ""):gsub(",", ""):gsub("%s+", ""):lower()
	local num, suf = clean:match("^([%d%.]+)([a-z]*)$")
	if not num then
		return nil
	end
	local n = tonumber(num)
	if not n or n <= 0 then
		return nil
	end
	if suf == "" then
		return n
	end
	local mult = SUFFIX[suf]
	if not mult then
		return nil
	end
	return n * mult
end

local function formatShort(n)
	if not n or n ~= n then
		return "?"
	end
	if n >= 1e39 then
		return ("%.1fDd"):format(n / 1e39)
	elseif n >= 1e36 then
		return ("%.1fUd"):format(n / 1e36)
	elseif n >= 1e33 then
		return ("%.1fDc"):format(n / 1e33)
	elseif n >= 1e30 then
		return ("%.1fNo"):format(n / 1e30)
	elseif n >= 1e27 then
		return ("%.1fOc"):format(n / 1e27)
	elseif n >= 1e24 then
		return ("%.1fSp"):format(n / 1e24)
	elseif n >= 1e21 then
		return ("%.1fSx"):format(n / 1e21)
	elseif n >= 1e18 then
		return ("%.1fQi"):format(n / 1e18)
	elseif n >= 1e15 then
		return ("%.1fQ"):format(n / 1e15)
	elseif n >= 1e12 then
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
			if type(v) == "number" and v >= 1 and v <= 90 then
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
					if (ln:find("tier") or ln:find("exp") or ln:find("pow")) and v <= 90 then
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

-- =========================================================
-- MERGE-POP IMMUNE STABLE SIZE TRACKING
-- Merge.io pulses part.Size upward (+20-35%) for ~0.3s during merge animations.
-- Tracking a 0.70s rolling minimum prevents transient spikes from making predators look like prey!
-- =========================================================
local stableSizeCache = setmetatable({}, { __mode = "k" }) -- [part] = { hist = { {t, s}, ... }, lastSampleT = 0 }
local threatLatchCache = setmetatable({}, { __mode = "k" }) -- [snakeModel] = { untilT, threatSize, threatExact }

local function getStableSizeX(part, now)
	local raw = part.Size.X
	local rec = stableSizeCache[part]
	if not rec then
		rec = { hist = { { t = now, s = raw } }, lastSampleT = now }
		stableSizeCache[part] = rec
		return raw
	end
	if now - rec.lastSampleT >= 0.05 then
		rec.lastSampleT = now
		rec.hist[#rec.hist + 1] = { t = now, s = raw }
		while #rec.hist > 1 and (now - rec.hist[1].t) > 0.70 do
			table.remove(rec.hist, 1)
		end
	end
	local minS = raw
	for i = 1, #rec.hist do
		if rec.hist[i].s < minS then
			minS = rec.hist[i].s
		end
	end
	return minS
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

local targetDice = true -- PRIORITY #1: Immediately target free white Dice (DiceNormal) across the entire map
local targetGifts = true -- PRIORITY #2: Target small free gifts sorted rarest -> least rarest (red/epic > blue/rare > common)
local targetPowerups = true -- PRIORITY #3: Target PowerOrbs (shield, speed, boost, magnet) below Dice & Gifts
local smartLeaderboardStrategy = true -- Auto-switch: KING #1 (hunt #2/#3/#4 rivals) <-> CLIMBER #2+ (evade + rapid growth)
local giftRadius = 1600 -- Full-map scan for rare small gifts
local powerupRadius = 450 -- Detour distance for non-gift PowerOrbs
local huntSnakes = true -- Hunt & cut edible bots and real players
local snipeBigTails = true -- Opportunistically bite safe tail segments of larger snakes
local alwaysBoostSmart = true -- Always boost on straightaways for max growth speed
local smartTurnBrake = true -- Release boost during sharp close-range turns so we NEVER orbit targets!
local antiCornerRing = true -- Use Arena-Ring + Multi-Threat Pincer Rollout Evasion
local avoidCornerTraps = true -- Reject targets deeper toward a wall/corner than a nearby giant threat
local autoLogRounds = true -- Append every completed round + 10s death black-box replay to MergeIO_Logs/rounds.json
local snakeAggression = 7 -- 1..10 hunt preference for high-tier prey snakes
local sizePriority = 8 -- 1..10 prioritizes largest cubes/snakes over smaller ones
local fleeRadius = 95 -- Base surface-to-surface gap (studs) to trigger evasion
local scanRadius = 420 -- Max floor cube scan radius

local currentTarget = nil
local currentTargetIsSnake = false
local currentTargetKind = "none"
local currentHeading = nil
local prevHeadPos = nil
local prevHeadT = 0
local mySpeed = 52
local targetDebugText = "Target: idle"
local lastExactRatio = 0

-- Flee state, hysteresis & arena-ring orbit commitment
local isFleeingState = false
local fleeLockUntil = 0
local lastFleeDir = nil
local orbitSign = 0
local jukeSide = 0
local jukeUntil = 0

-- Anti-circle & unreachable-target tracking
local unreachableTargets = setmetatable({}, { __mode = "k" }) -- [part] = expireTime
local lockPart = nil
local lockIsSnake = false
local lockStartT = 0
local lockBestDist = 1e9
local lockLastProgressT = 0
local lockIsPickup = false
local lockIsTopRival = false
local lockPickupRoot = nil
local lockTouchStartT = 0
local pickupTouchedAt = setmetatable({}, { __mode = "k" }) -- [part/root] = firstTouchClock (NEVER resets on overshoot!)
local currentTargetRoot = nil
local currentTargetRivalRank = 0
local bypassSide = 0 -- +1 left, -1 right commitment for shortest-tangent obstacle navigation
local bypassTargetPart = nil

-- Live Leaderboard Strategy State ("KING" when #1, "CLIMB" when #2+)
local currentStrategyMode = "CLIMB"
local currentLeaderboardRank = 0
local hudLeaderboardCache = { t = 0, myRank = nil, topNames = {} }
local diceUiCache = { t = 0, active = false }
local trailBuf = {}
local lastTrailT = 0
local antiCircleUntil = 0
local antiCircleDir = nil

-- Real-time unfrozen velocity cache for enemy snake segments (samples at >= 0.045s windows!)
local segVelCache = setmetatable({}, { __mode = "k" }) -- [part] = { x, z, vx, vz, t, samples }

-- Precomputed 24 compass unit directions (15-degree steps) & 8 arena-probe directions
local RAYS_24 = {}
for i = 0, 23 do
	local a = (i / 24) * math.pi * 2
	RAYS_24[i + 1] = Vector3.new(math.cos(a), 0, math.sin(a))
end

local RAYS_8 = {}
for i = 0, 7 do
	local a = (i / 8) * math.pi * 2
	RAYS_8[i + 1] = { x = math.cos(a), z = math.sin(a) }
end

-- 6-step rollout over 1.00s
local ROLLOUT_T = { 0.12, 0.25, 0.40, 0.58, 0.78, 1.00 }

-- =========================================================
-- TRUE OUTER ARENA BOUNDS (Immune to Internal Grey Obstacle Hallucinations)
-- =========================================================
local trueBounds = {
	valid = false,
	minX = 1e9,
	maxX = -1e9,
	minZ = 1e9,
	maxZ = -1e9,
	lastScanT = 0,
}

local function updateTrueArenaBounds(me)
	local now = os.clock()
	if trueBounds.valid and (now - trueBounds.lastScanT) < 1.5 then
		return
	end
	local v = view()
	if not v then
		return
	end
	trueBounds.lastScanT = now

	local minX, maxX = trueBounds.minX, trueBounds.maxX
	local minZ, maxZ = trueBounds.minZ, trueBounds.maxZ
	local count = 0

	for _, c in ipairs(v:GetChildren()) do
		if c.Name == "Cube" and c:IsA("BasePart") then
			local p = c.Position
			if p.Y > -500 and p.Y < 80 then
				if p.X < minX then minX = p.X end
				if p.X > maxX then maxX = p.X end
				if p.Z < minZ then minZ = p.Z end
				if p.Z > maxZ then maxZ = p.Z end
				count = count + 1
			end
		end
	end

	if me and me.Parent then
		local mp = me.Position
		if mp.X < minX then minX = mp.X end
		if mp.X > maxX then maxX = mp.X end
		if mp.Z < minZ then minZ = mp.Z end
		if mp.Z > maxZ then maxZ = mp.Z end
	end

	if count >= 12 and (maxX - minX) >= 240 and (maxZ - minZ) >= 240 then
		trueBounds.minX = minX
		trueBounds.maxX = maxX
		trueBounds.minZ = minZ
		trueBounds.maxZ = maxZ
		trueBounds.valid = true
	end
end

-- =========================================================
-- WALL RAYCASTING & DYNAMIC ARENA GEOMETRY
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
	local maxCheck = math.min(dist - (stopEarly or 0), 220)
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
	local step = math.max(5, half * 0.95)
	local d = step
	while d <= maxDist do
		if isPointBlocked(w, x + dir.X * d, z + dir.Z * d, half) then
			return d - step
		end
		d = d + step
	end
	return maxDist
end

local function wallClearanceLong(w, x, z, rx, rz, half, maxDist)
	if not w then
		return maxDist
	end
	local fineEnd = math.min(90, maxDist)
	local d = 10
	while d <= fineEnd do
		if isPointBlocked(w, x + rx * d, z + rz * d, half) then
			return math.max(0, d - 10)
		end
		d = d + 10
	end
	if maxDist <= fineEnd then
		return maxDist
	end
	d = fineEnd + 32
	while d <= maxDist do
		if isPointBlocked(w, x + rx * d, z + rz * d, half) then
			return math.max(fineEnd, d - 32)
		end
		d = d + 32
	end
	return maxDist
end

local arenaCache = { t = 0, x = 0, z = 0, data = nil }
local function getArenaGeometry(w, mpX, mpZ, myHalf, me)
	updateTrueArenaBounds(me)

	local now = os.clock()
	if arenaCache.data and (now - arenaCache.t) < 0.10 then
		local movedSq = (mpX - arenaCache.x) ^ 2 + (mpZ - arenaCache.z) ^ 2
		if movedSq < (18 * 18) then
			return arenaCache.data
		end
	end

	local probeMax = trueBounds.valid and 260 or 680
	local clr = {}
	local ox, oz = 0, 0
	local minLocalWall = probeMax
	for i = 1, 8 do
		local r = RAYS_8[i]
		local c = wallClearanceLong(w, mpX, mpZ, r.x, r.z, myHalf, probeMax)
		clr[i] = c
		ox = ox + r.x * c
		oz = oz + r.z * c
		if c < minLocalWall then
			minLocalWall = c
		end
	end

	local cxEst, czEst, arenaHX, arenaHZ
	if trueBounds.valid then
		local pad = 16
		cxEst = (trueBounds.minX + trueBounds.maxX) * 0.5
		czEst = (trueBounds.minZ + trueBounds.maxZ) * 0.5
		arenaHX = math.max(150, (trueBounds.maxX - trueBounds.minX) * 0.5 + pad)
		arenaHZ = math.max(150, (trueBounds.maxZ - trueBounds.minZ) * 0.5 + pad)
	else
		local cPX, cPZ, cNX, cNZ = clr[1], clr[3], clr[5], clr[7]
		cxEst = mpX + (cPX - cNX) * 0.5
		czEst = mpZ + (cPZ - cNZ) * 0.5
		arenaHX = math.max(150, (cPX + cNX) * 0.5)
		arenaHZ = math.max(150, (cPZ + cNZ) * 0.5)
	end

	local dwx = math.max(0, arenaHX - math.abs(mpX - cxEst))
	local dwz = math.max(0, arenaHZ - math.abs(mpZ - czEst))
	local minOuterWall = math.min(dwx, dwz)
	local cornerRoom = dwx + dwz

	local toCX, toCZ = cxEst - mpX, czEst - mpZ
	local toCMag = math.sqrt(toCX * toCX + toCZ * toCZ)
	if toCMag > 1 then
		ox = ox + (toCX / toCMag) * 220
		oz = oz + (toCZ / toCMag) * 220
	end
	local openMag = math.sqrt(ox * ox + oz * oz)
	local openUX = openMag > 1 and (ox / openMag) or 0
	local openUZ = openMag > 1 and (oz / openMag) or 0

	-- Separate outer-wall pressure from internal obstacle proximity!
	local outerWallPressure = math.clamp((250 - minOuterWall) / 180, 0, 1)
	local wallPressure = math.clamp((260 - math.min(minOuterWall, minLocalWall)) / 200, 0, 1)

	local data = {
		cx = cxEst,
		cz = czEst,
		hx = arenaHX,
		hz = arenaHZ,
		openUX = openUX,
		openUZ = openUZ,
		openMag = openMag,
		minWall = minOuterWall,
		minLocalWall = minLocalWall,
		cornerRoom = cornerRoom,
		outerWallPressure = outerWallPressure,
		wallPressure = wallPressure,
		fromTrueBounds = trueBounds.valid,
	}
	arenaCache = { t = now, x = mpX, z = mpZ, data = data }
	return data
end

-- =========================================================

-- =========================================================
-- PRIORITY #1 FREE WHITE DICE > PRIORITY #2 RAREST-TO-LEAST-RAREST SMALL GIFTS > PRIORITY #3 POWERORBS
-- Cards are ignored. Paid dice (DiceGolden/DicePink) and paid Robux gifts are skipped.
-- =========================================================
local PAID_DICE_PATTERNS = {
	"gold", "yellow", "pink", "purple", "rainbow", "mythic",
	"epic", "legend", "vip", "robux", "paid", "premium",
	"super", "mega", "ultra",
}

local FREE_DICE_EXACT = {
	dicenormal = true,
	normaldice = true,
	whitedice = true,
	dicewhite = true,
	freedice = true,
	dicefree = true,
	regulardice = true,
	dice = true,
}

local PAID_TEXT_KEYWORDS = {
	"robux", "r$", "buy", "purchase", "shop", "store", "gamepass",
	"vip", "skins", "leaderboard", "top ", "discord", "group",
	"code", "coming soon", "fountain", "teleport", "lobby", "invite",
}

-- Gift rarity ranking (higher = rarer, strictly prioritized rarest -> least rarest)
local GIFT_RARITY_RULES = {
	{ tier = 10, name = "Secret", patterns = { "secret", "divine", "celestial", "cosmic", "godly", "exotic", "omega" } },
	{ tier = 9, name = "Mythic", patterns = { "mythic", "rainbow", "prismatic", "chroma" } },
	{ tier = 8, name = "Legendary", patterns = { "legend", "gold", "golden", "orange", "amber" } },
	{ tier = 7, name = "Epic/Red", patterns = { "epic", "red", "crimson", "ruby", "scarlet", "purple", "violet" } },
	{ tier = 6, name = "Super/Pink", patterns = { "super", "ultra", "pink", "magenta", "rose" } },
	{ tier = 5, name = "Rare/Blue", patterns = { "rare", "blue", "cyan", "azure", "sapphire", "aqua" } },
	{ tier = 4, name = "Uncommon/Green", patterns = { "uncommon", "green", "emerald", "lime" } },
	{ tier = 3, name = "Common", patterns = { "common", "normal", "basic", "small", "white", "gray", "grey", "yellow" } },
}

local livePickupRegistry = setmetatable({}, { __mode = "k" })
local discoveredPickupsMap = {}
local discoveredPickupsList = {}
local pickupCache = { t = 0, dice = {}, gifts = {}, powerups = {} }
local pickupAddedConn = nil

local function strMatchesAny(s, list)
	if not s or s == "" then
		return false
	end
	for i = 1, #list do
		if s:find(list[i]) then
			return true
		end
	end
	return false
end

local function readAllGuiTexts(inst)
	local parts = {}
	local hasVisibleGui = false
	for _, desc in ipairs(inst:GetDescendants()) do
		if desc:IsA("BillboardGui") or desc:IsA("SurfaceGui") then
			if desc.Enabled ~= false then
				hasVisibleGui = true
			end
		elseif desc:IsA("TextLabel") and desc.Visible then
			local txt = desc.Text
			if type(txt) == "string" and txt ~= "" then
				local clean = txt:gsub("<[^>]+>", ""):gsub("%s+", " "):match("^%s*(.-)%s*$")
				if clean and clean ~= "" then
					parts[#parts + 1] = clean
				end
			end
		end
	end
	if #parts == 0 then
		return "", "", hasVisibleGui
	end
	local rawJoined = table.concat(parts, " | ")
	return rawJoined, rawJoined:lower(), hasVisibleGui
end

local function readAttrSummary(inst)
	if not inst or type(inst.GetAttributes) ~= "function" then
		return nil, ""
	end
	local attrs = inst:GetAttributes()
	local map = {}
	local hintParts = {}
	local count = 0
	for k, v in pairs(attrs) do
		count = count + 1
		if type(v) == "number" or type(v) == "boolean" or type(v) == "string" then
			map[tostring(k)] = v
		else
			map[tostring(k)] = tostring(v)
		end
		hintParts[#hintParts + 1] = tostring(k):lower()
		if type(v) == "string" then
			hintParts[#hintParts + 1] = v:lower()
		end
	end
	return (count > 0 and map or nil), table.concat(hintParts, " ")
end

local function hasPaidCostAttr(attrs)
	if not attrs then
		return false
	end
	for k, v in pairs(attrs) do
		local lk = tostring(k):lower()
		if (lk:find("robux") or lk:find("price") or lk:find("cost") or lk:find("productid")) and type(v) == "number" and v > 0 then
			return true
		end
	end
	return false
end

local function inspectPickupVisuals(obj)
	if not obj or not obj.Parent then
		return nil
	end

	local corePart = nil
	local pos = nil
	local horizDim = 0
	local vertDim = 0
	local anySolidVisible = false
	local hasFx = false
	local mainColor = nil

	if obj:IsA("BasePart") then
		corePart = obj
		pos = obj.Position
		horizDim = math.max(obj.Size.X, obj.Size.Z)
		vertDim = obj.Size.Y
		anySolidVisible = obj.Transparency < 0.98
		mainColor = obj.Color
	elseif obj:IsA("Model") then
		local bestScore = -1e9
		for _, d in ipairs(obj:GetDescendants()) do
			if d:IsA("BasePart") then
				local sz = d.Size
				local hd = math.max(sz.X, sz.Z)
				if d.Transparency < 0.98 then
					anySolidVisible = true
				end
				local sc = (d.Transparency < 0.98 and 100 or 0)
					+ (sz.Y <= 25 and 40 or -30)
					+ (hd <= 24 and 30 or -20)
					- hd * 0.4
				if sc > bestScore then
					bestScore = sc
					corePart = d
				end
			end
		end
		if not corePart then
			corePart = obj.PrimaryPart
		end
		if corePart then
			pos = corePart.Position
			horizDim = math.max(corePart.Size.X, corePart.Size.Z)
			vertDim = corePart.Size.Y
			mainColor = corePart.Color
		else
			local okPiv, cf = pcall(function()
				return obj:GetPivot()
			end)
			if okPiv and cf then
				pos = cf.Position
			end
		end
	else
		return nil
	end

	if not pos then
		return nil
	end

	for _, d in ipairs(obj:GetDescendants()) do
		if d:IsA("ParticleEmitter") or d:IsA("Beam") or d:IsA("Trail") or d:IsA("PointLight") then
			if d.Enabled ~= false then
				hasFx = true
				break
			end
		elseif d:IsA("Decal") or d:IsA("Texture") or d:IsA("ImageLabel") then
			hasFx = true
			break
		elseif (d:IsA("BillboardGui") or d:IsA("SurfaceGui")) and d.Enabled ~= false then
			hasFx = true
			break
		end
	end

	local labelRaw, labelLower, hasGui = readAllGuiTexts(obj)
	return {
		part = corePart,
		pos = pos,
		horizDim = horizDim,
		vertDim = vertDim,
		color = mainColor,
		visible = anySolidVisible or hasFx or hasGui,
		anySolidVisible = anySolidVisible,
		hasFx = hasFx,
		hasGui = hasGui,
		labelRaw = labelRaw,
		labelLower = labelLower,
	}
end

local function scoreGiftRarity(nameLower, labelLower, attrHint, color)
	local combined = (nameLower or "") .. " " .. (labelLower or "") .. " " .. (attrHint or "")
	for _, rule in ipairs(GIFT_RARITY_RULES) do
		if strMatchesAny(combined, rule.patterns) then
			return rule.tier, rule.name
		end
	end
	-- Color fallback for small red/blue/purple/gold/green gifts without explicit rarity name
	if color then
		local r, g, b = color.R, color.G, color.B
		if r > 0.72 and g > 0.45 and b < 0.25 then
			return 8, "Gold"
		elseif r > 0.62 and g < 0.36 and b < 0.36 then
			return 7, "Red"
		elseif r > 0.48 and b > 0.55 and g < 0.38 then
			return 7, "Purple"
		elseif r > 0.68 and b > 0.45 and g < 0.52 then
			return 6, "Pink"
		elseif b > 0.55 and r < 0.38 then
			return 5, "Blue"
		elseif g > 0.55 and r < 0.38 and b < 0.45 then
			return 4, "Green"
		end
	end
	return 2, "Gift"
end

local function recordDiscoveredPickup(kind, obj, labelRaw, pos, rarityTier)
	if #discoveredPickupsList >= 60 then
		return
	end
	local okFull, fullPath = pcall(function()
		return obj:GetFullName()
	end)
	local key = kind .. "|" .. (obj.Name or "?") .. "|" .. (labelRaw or "")
	if discoveredPickupsMap[key] then
		return
	end
	discoveredPickupsMap[key] = true
	discoveredPickupsList[#discoveredPickupsList + 1] = {
		kind = kind,
		name = obj.Name,
		class = obj.ClassName,
		label = labelRaw ~= "" and labelRaw or nil,
		rarity = rarityTier,
		path = okFull and fullPath or obj.Name,
		x = round1(pos.X),
		z = round1(pos.Z),
	}
end

local function isInPlayableArena(pos, mpY)
	if not pos then
		return false, "no_pos"
	end
	if pos.Y <= -350 then
		return false, "pooled_underground"
	end
	if pos.Y > mpY + 65 then
		return false, "too_high"
	end
	if trueBounds.valid then
		local pad = 95
		if pos.X < (trueBounds.minX - pad) or pos.X > (trueBounds.maxX + pad)
			or pos.Z < (trueBounds.minZ - pad) or pos.Z > (trueBounds.maxZ + pad)
		then
			return false, "outside_arena"
		end
	end
	return true, nil
end

-- Detects if the Dice roll/growing popup is currently active on screen (so we NEVER orbit a claimed Dice!)
local function isDiceRollingUiActive()
	local now = os.clock()
	if (now - diceUiCache.t) < 0.20 then
		return diceUiCache.active
	end
	diceUiCache.t = now
	local active = false
	pcall(function()
		for _, desc in ipairs(MS:GetDescendants()) do
			if desc:IsA("TextLabel") and desc.Visible then
				local txt = desc.Text
				if type(txt) == "string" and txt ~= "" then
					local low = txt:lower()
					if low:find("dice %- growing") or low:find("rolling%.%.%.") or low == "re-roll" then
						active = true
						break
					end
				end
			end
		end
	end)
	diceUiCache.active = active
	return active
end

-- Classify an item inside Workspace.GiftDrops:
--   -> "dice" if FREE white DiceNormal (skips DiceGolden, DicePink, paid dice)
--   -> "gift" if FREE small gift (GiftEpic, GiftRare, GiftCommon, small red/blue gift, etc.)
local function classifyGiftDrop(obj, mpY)
	local nLow = obj.Name:lower()
	local vis = inspectPickupVisuals(obj)
	if not vis or not vis.part then
		return nil, "no_part"
	end
	local inArena, arenaReason = isInPlayableArena(vis.pos, mpY)
	if not inArena then
		return nil, arenaReason
	end
	if not vis.visible then
		return nil, "invisible"
	end
	if vis.labelLower ~= "" and strMatchesAny(vis.labelLower, PAID_TEXT_KEYWORDS) then
		return nil, "paid_text"
	end
	local attrs, attrHint = readAttrSummary(obj)
	if hasPaidCostAttr(attrs) then
		return nil, "paid_attr"
	end

	-- 1. Check Dice (ONLY free white DiceNormal; strictly skip DiceGolden / DicePink / paid dice!)
	if nLow:find("dice") then
		if strMatchesAny(nLow, PAID_DICE_PATTERNS) then
			return nil, "paid_dice_skipped"
		end
		local isFreeDice = FREE_DICE_EXACT[nLow]
			or nLow:find("normal") ~= nil
			or nLow:find("white") ~= nil
			or nLow:find("free") ~= nil
			or nLow:find("small") ~= nil
		if not isFreeDice then
			return nil, "non_normal_dice"
		end
		local disp = vis.labelRaw ~= "" and vis.labelRaw or obj.Name
		return {
			kind = "dice",
			root = obj,
			part = vis.part,
			label = disp,
			rarity = 100,
			rarityName = "NormalDice",
			x = vis.pos.X,
			z = vis.pos.Z,
			y = vis.pos.Y,
			sz = vis.horizDim,
		}, nil
	end

	-- 2. Check Small Gifts (GiftEpic, GiftRare, GiftLegendary, GiftCommon, red/blue gift, etc.)
	if nLow:find("gift") or nLow:find("present") or nLow:find("box") or nLow:find("crate") or nLow:find("chest") then
		if vis.horizDim > 26 then
			return nil, "gift_too_large"
		end
		local rTier, rName = scoreGiftRarity(nLow, vis.labelLower, attrHint, vis.color)
		local disp = vis.labelRaw ~= "" and vis.labelRaw or obj.Name
		return {
			kind = "gift",
			root = obj,
			part = vis.part,
			label = disp,
			rarity = rTier,
			rarityName = rName,
			x = vis.pos.X,
			z = vis.pos.Z,
			y = vis.pos.Y,
			sz = vis.horizDim,
		}, nil
	end

	return nil, "unrecognized_drop"
end

-- Classify an item inside Workspace.PowerOrbs:
--   -> Promotes any small red/blue gift inside PowerOrbs to "gift" [P2] with rarity tier!
--   -> All other active orbs become "powerup" [P3] (strictly below Normal Dice & Small Gifts).
local function classifyPowerOrb(obj, mpY)
	if not (obj:IsA("BasePart") or obj:IsA("Model")) then
		return nil, "not_part_or_model"
	end
	local vis = inspectPickupVisuals(obj)
	if not vis or not vis.part then
		return nil, "no_part"
	end
	local inArena, arenaReason = isInPlayableArena(vis.pos, mpY)
	if not inArena then
		return nil, arenaReason
	end
	if not vis.visible then
		return nil, "invisible"
	end
	if vis.labelLower ~= "" and strMatchesAny(vis.labelLower, PAID_TEXT_KEYWORDS) then
		return nil, "paid_text"
	end
	local attrs, attrHint = readAttrSummary(obj)
	if hasPaidCostAttr(attrs) then
		return nil, "paid_attr"
	end

	local nLow = obj.Name:lower()
	local attrName = attrs and (attrs.Power or attrs.Type or attrs.OrbType or attrs.Name or attrs.Kind or attrs.Buff or attrs.Ability or attrs.Rarity) or nil
	local disp = (vis.labelRaw ~= "" and vis.labelRaw)
		or (type(attrName) == "string" and attrName ~= "" and attrName)
		or obj.Name
	local dispLow = disp:lower()

	-- If this PowerOrb is actually a small gift/present/rarity box, treat it as Priority #2 Gift!
	local isGiftOrb = nLow:find("gift") or nLow:find("present") or dispLow:find("gift") or dispLow:find("present")
	if isGiftOrb then
		local rTier, rName = scoreGiftRarity(nLow, dispLow, attrHint, vis.color)
		return {
			kind = "gift",
			root = obj,
			part = vis.part,
			label = disp,
			rarity = rTier,
			rarityName = rName,
			x = vis.pos.X,
			z = vis.pos.Z,
			y = vis.pos.Y,
			sz = vis.horizDim,
		}, nil
	end

	-- Otherwise standard PowerOrb (shield, boost, speed, magnet, etc.) — Priority #3
	local rTier, rName = scoreGiftRarity(nLow, dispLow, attrHint, vis.color)
	return {
		kind = "powerup",
		root = obj,
		part = vis.part,
		label = disp,
		rarity = rTier,
		rarityName = rName,
		x = vis.pos.X,
		z = vis.pos.Z,
		y = vis.pos.Y,
		sz = vis.horizDim,
	}, nil
end

local function installPickupWatcher()
	if pickupAddedConn then
		return
	end
	pickupAddedConn = workspace.DescendantAdded:Connect(function(desc)
		if not alive then
			return
		end
		local par = desc.Parent
		if not par then
			return
		end
		local pName = par.Name
		if pName == "GiftDrops" or pName == "PowerOrbs" then
			livePickupRegistry[desc] = true
			pickupCache.t = 0
		end
	end)
end

local function scanWorldPickups(me)
	local now = os.clock()
	if not targetDice and not targetGifts and not targetPowerups then
		return {}, {}, {}
	end
	if now - pickupCache.t < 0.16 then
		return pickupCache.dice, pickupCache.gifts, pickupCache.powerups
	end

	local mpY = me.Position.Y
	local diceList = {}
	local giftList = {}
	local powerupList = {}
	local seen = {}

	-- 1. Scan Workspace.GiftDrops -> Free DiceNormal [P1] & Small Gifts [P2]
	if targetDice or targetGifts then
		local giftDrops = workspace:FindFirstChild("GiftDrops")
		if giftDrops then
			for _, ch in ipairs(giftDrops:GetChildren()) do
				if not seen[ch] then
					seen[ch] = true
					local entry = classifyGiftDrop(ch, mpY)
					if entry then
						if entry.kind == "dice" and targetDice then
							recordDiscoveredPickup("dice", ch, entry.label, Vector3.new(entry.x, entry.y, entry.z), entry.rarity)
							diceList[#diceList + 1] = entry
						elseif entry.kind == "gift" and targetGifts then
							recordDiscoveredPickup("gift", ch, entry.label, Vector3.new(entry.x, entry.y, entry.z), entry.rarity)
							giftList[#giftList + 1] = entry
						end
					end
				end
			end
		end
	end

	-- 2. Scan Workspace.PowerOrbs -> Any gift orbs promote to [P2], other orbs go to [P3]
	if targetGifts or targetPowerups then
		local powerOrbs = workspace:FindFirstChild("PowerOrbs")
		if powerOrbs then
			local function handleOrb(obj)
				if seen[obj] then
					return
				end
				seen[obj] = true
				local entry = classifyPowerOrb(obj, mpY)
				if not entry then
					return
				end
				if entry.kind == "gift" and targetGifts then
					recordDiscoveredPickup("gift", obj, entry.label, Vector3.new(entry.x, entry.y, entry.z), entry.rarity)
					giftList[#giftList + 1] = entry
				elseif entry.kind == "powerup" and targetPowerups then
					recordDiscoveredPickup("powerup", obj, entry.label, Vector3.new(entry.x, entry.y, entry.z), entry.rarity)
					powerupList[#powerupList + 1] = entry
				end
			end

			for _, ch in ipairs(powerOrbs:GetChildren()) do
				if ch:IsA("Folder") then
					for _, sub in ipairs(ch:GetChildren()) do
						handleOrb(sub)
					end
				else
					handleOrb(ch)
				end
			end
		end
	end

	pickupCache.t = now
	pickupCache.dice = diceList
	pickupCache.gifts = giftList
	pickupCache.powerups = powerupList
	return diceList, giftList, powerupList
end

local function buildWorkspacePickupDebugDump(me)
	local mpY = me and me.Position.Y or 0
	local diceList, giftList, powerupList = {}, {}, {}
	if me then
		pickupCache.t = 0
		diceList, giftList, powerupList = scanWorldPickups(me)
	end

	local function summarizeEntry(e)
		return {
			kind = e.kind,
			label = e.label,
			rarity = e.rarity,
			rarityName = e.rarityName,
			x = round1(e.x),
			y = round1(e.y),
			z = round1(e.z),
			sz = round1(e.sz),
		}
	end

	local diceOut, giftOut, powOut = {}, {}, {}
	for _, e in ipairs(diceList) do diceOut[#diceOut + 1] = summarizeEntry(e) end
	for _, e in ipairs(giftList) do giftOut[#giftOut + 1] = summarizeEntry(e) end
	for _, e in ipairs(powerupList) do powOut[#powOut + 1] = summarizeEntry(e) end

	local giftDropsRaw = {}
	local gd = workspace:FindFirstChild("GiftDrops")
	if gd then
		for _, ch in ipairs(gd:GetChildren()) do
			local entry, reason = classifyGiftDrop(ch, mpY)
			local vis = inspectPickupVisuals(ch)
			local attrs = readAttrSummary(ch)
			giftDropsRaw[#giftDropsRaw + 1] = {
				name = ch.Name,
				class = ch.ClassName,
				acceptedKind = entry and entry.kind or nil,
				rarity = entry and entry.rarity or nil,
				reason = reason,
				label = vis and vis.labelRaw or nil,
				pos = vis and { x = round1(vis.pos.X), y = round1(vis.pos.Y), z = round1(vis.pos.Z) } or nil,
				horizDim = vis and round1(vis.horizDim) or nil,
				color = vis and vis.color and { round2(vis.color.R), round2(vis.color.G), round2(vis.color.B) } or nil,
				attrs = attrs,
			}
		end
	end

	local powerOrbsRaw = {}
	local po = workspace:FindFirstChild("PowerOrbs")
	if po then
		for i, ch in ipairs(po:GetChildren()) do
			if i > 20 then break end
			local entry, reason = classifyPowerOrb(ch, mpY)
			local vis = inspectPickupVisuals(ch)
			local attrs = readAttrSummary(ch)
			powerOrbsRaw[#powerOrbsRaw + 1] = {
				name = ch.Name,
				class = ch.ClassName,
				acceptedKind = entry and entry.kind or nil,
				rarity = entry and entry.rarity or nil,
				reason = reason,
				label = vis and vis.labelRaw or nil,
				pos = vis and { x = round1(vis.pos.X), y = round1(vis.pos.Y), z = round1(vis.pos.Z) } or nil,
				horizDim = vis and round1(vis.horizDim) or nil,
				color = vis and vis.color and { round2(vis.color.R), round2(vis.color.G), round2(vis.color.B) } or nil,
				attrs = attrs,
			}
		end
	end

	return {
		scriptVersion = CONFIG.SCRIPT_VERSION,
		strategyMode = currentStrategyMode,
		leaderboardRank = currentLeaderboardRank,
		hudLeaderboard = hudLeaderboardCache.topNames,
		detectedDiceNow = diceOut,
		detectedGiftsNow = giftOut,
		detectedPowerupsNow = powOut,
		giftDropsRaw = giftDropsRaw,
		powerOrbsRaw = powerOrbsRaw,
		discoveredThisSession = discoveredPickupsList,
	}
end

-- =========================================================
-- SHORTEST-TANGENT OBSTACLE BYPASS (Fastest Path to Dice / Gifts / #2-#4 Rivals!)
-- Evaluates tightest left vs right tangent around blocking walls and commits to the shortest path!
-- =========================================================
local BYPASS_ANGLES_RAD = {
	math.rad(15), math.rad(28), math.rad(42), math.rad(56),
	math.rad(70), math.rad(85), math.rad(102), math.rad(120),
}

local function steerFastestToPoint(me, myStableSz, targetPart, goalPos, threatSnakes, threatHeads)
	local w = genv.MERGE_WORLD
	local mp = me.Position
	local mpX, mpZ = mp.X, mp.Z
	local gx, gz = goalPos.X, goalPos.Z
	local dx, dz = gx - mpX, gz - mpZ
	local dist = math.sqrt(dx * dx + dz * dz)
	if dist < 0.05 then
		return currentHeading
	end
	local ux, uz = dx / dist, dz / dist
	local rawDir = Vector3.new(ux, 0, uz)

	if targetPart ~= bypassTargetPart then
		bypassTargetPart = targetPart
		bypassSide = 0
	end

	if not w then
		return rawDir
	end

	local myHalf = (myStableSz or me.Size.X) * 0.5 + 1.5
	local stopEarly = math.min(dist * 0.35, myHalf * 0.65 + 4)

	-- 1. If the direct line to goal is completely wall-free -> fly 100% straight!
	if not isSegmentBlockedByWall(w, mpX, mpZ, gx, gz, myHalf, stopEarly) then
		bypassSide = 0
		return rawDir
	end

	-- 2. Obstacle blocks direct line -> find shortest-total-length tangent around left (+1) vs right (-1)
	local hitD = wallClearanceLong(w, mpX, mpZ, ux, uz, myHalf, math.min(dist, 210))
	local baseAng = math.atan2(uz, ux)
	local probeLen = math.clamp(hitD + myHalf + 34, 65, math.min(dist, 185))

	local bestCost = 1e18
	local bestDir = nil
	local bestSide = bypassSide

	for _, side in ipairs({ 1, -1 }) do
		for _, angOff in ipairs(BYPASS_ANGLES_RAD) do
			local ang = baseAng + side * angOff
			local rx, rz = math.cos(ang), math.sin(ang)
			local clr = wallClearanceLong(w, mpX, mpZ, rx, rz, myHalf, probeLen)
			if clr >= math.min(probeLen * 0.80, 48) then
				local stepD = math.min(clr, probeLen)
				local cx, cz = mpX + rx * stepD, mpZ + rz * stepD
				local remD = math.sqrt((gx - cx) ^ 2 + (gz - cz) ^ 2)
				local losClear = not isSegmentBlockedByWall(w, cx, cz, gx, gz, myHalf, stopEarly)

				-- Penalize detours that push close to any lethal threat
				local threatPen = 0
				if #threatHeads > 0 then
					for _, th in ipairs(threatHeads) do
						if th.gap < fleeRadius + 160 then
							local gCorner = math.sqrt((cx - th.x) ^ 2 + (cz - th.z) ^ 2) - (myHalf + th.half)
							if gCorner < fleeRadius + 25 then
								threatPen = threatPen + (fleeRadius + 25 - gCorner) * 14
							end
						end
					end
				end

				-- Strong side-commitment (-48 studs) prevents left/right flip-flopping mid-detour!
				local sideBonus = (bypassSide ~= 0 and side == bypassSide) and -48 or 0
				local totalCost = stepD + remD + (losClear and 0 or 44) + threatPen + sideBonus
				if totalCost < bestCost then
					bestCost = totalCost
					bestDir = Vector3.new(rx, 0, rz)
					bestSide = side
				end
				break -- Found tightest clearing tangent on this side
			end
		end
	end

	if bestDir then
		bypassSide = bestSide
		return bestDir
	end

	return nil
end

-- =========================================================
-- INTELLIGENT LEADERBOARD RANKER (#1 KING vs #2+ CLIMBER STRATEGY)
-- Cross-checks Top Cubes! HUD leaderboard with live CubeView snake sizes!
-- =========================================================
local function readHudLeaderboard()
	local now = os.clock()
	if (now - hudLeaderboardCache.t) < 0.45 then
		return hudLeaderboardCache.myRank, hudLeaderboardCache.topNames
	end
	hudLeaderboardCache.t = now

	local myRank = nil
	local topNames = {}

	pcall(function()
		local titleLbl = nil
		for _, desc in ipairs(MS:GetDescendants()) do
			if desc:IsA("TextLabel") and desc.Visible then
				local t = desc.Text
				if type(t) == "string" and t:lower():find("top cubes") then
					titleLbl = desc
					break
				end
			end
		end
		if not titleLbl then
			return
		end

		local boardRoot = titleLbl.Parent
		-- Climb one level if the title sits in a small header frame
		if boardRoot and boardRoot.Parent and #boardRoot:GetDescendants() < 12 then
			boardRoot = boardRoot.Parent
		end
		if not boardRoot then
			return
		end

		local myUserLow = LP.Name:lower()
		local myDispLow = LP.DisplayName:lower()
		local rows = {}

		for _, desc in ipairs(boardRoot:GetDescendants()) do
			if desc:IsA("TextLabel") and desc.Visible and desc ~= titleLbl then
				local txt = desc.Text
				if type(txt) == "string" and txt ~= "" then
					local clean = txt:gsub("<[^>]+>", ""):match("^%s*(.-)%s*$")
					local low = clean:lower()
					-- Ignore pure rank numbers ("1", "2") and pure score values ("19.8Oc", "1.2Oc")
					if clean ~= "" and not low:find("top cubes") and not low:match("^%d+$") and not parseValueText(clean) then
						rows[#rows + 1] = {
							y = desc.AbsolutePosition.Y,
							name = clean,
							low = low,
						}
					end
				end
			end
		end

		table.sort(rows, function(a, b)
			return a.y < b.y
		end)

		-- Deduplicate rows at virtually the same Y coordinate
		local uniqueRows = {}
		for _, r in ipairs(rows) do
			local last = uniqueRows[#uniqueRows]
			if not last or math.abs(r.y - last.y) > 8 then
				uniqueRows[#uniqueRows + 1] = r
			end
		end

		for rankIdx, r in ipairs(uniqueRows) do
			topNames[rankIdx] = r.name
			if r.low == "you" or r.low == myUserLow or r.low == myDispLow then
				myRank = rankIdx
			end
		end
	end)

	hudLeaderboardCache.myRank = myRank
	hudLeaderboardCache.topNames = topNames
	return myRank, topNames
end

-- Assigns live rival rank (2, 3, 4, ...) to every edible snake and selects KING vs CLIMB mode!
local function updateLeaderboardStrategy(me, myStableSz, threatHeads, preySnakes)
	local hudRank, topNames = readHudLeaderboard()
	local mySize = myStableSz or me.Size.X
	local myExact = readExactCubeValue(me, true)

	local biggerCount = 0
	for _, th in ipairs(threatHeads) do
		local strictlyBigger
		if myExact and th.exact then
			strictlyBigger = th.exact > myExact * 1.001
		else
			strictlyBigger = th.sz > mySize * 1.004
		end
		if strictlyBigger then
			biggerCount = biggerCount + 1
		end
	end

	-- Rank all edible full-prey snakes descending by real size/value (top rival = #2 when we are #1!)
	local edibleRivals = {}
	if preySnakes then
		for _, sn in ipairs(preySnakes) do
			sn.rivalRank = nil
			if sn.fullPrey then
				edibleRivals[#edibleRivals + 1] = sn
			end
		end
	end

	table.sort(edibleRivals, function(a, b)
		if a.headExact and b.headExact and a.headExact ~= b.headExact then
			return a.headExact > b.headExact
		end
		return a.headSize > b.headSize
	end)

	local worldRank = biggerCount + 1
	local effectiveRank = hudRank and math.max(hudRank, worldRank) or worldRank
	currentLeaderboardRank = effectiveRank

	local rankBase = (effectiveRank == 1) and 1 or effectiveRank
	for idx, sn in ipairs(edibleRivals) do
		sn.rivalRank = rankBase + idx -- When we are #1: biggest edible rival = #2, next = #3, next = #4!
	end

	local isKing = smartLeaderboardStrategy
		and (effectiveRank == 1)
		and (biggerCount == 0)
		and (#edibleRivals > 0)

	currentStrategyMode = isKing and "KING" or "CLIMB"
	return isKing, effectiveRank, edibleRivals, topNames
end

-- =========================================================
-- BLACK-BOX FLIGHT RECORDER & PERSISTENT JSON ROUND LOGGER
-- =========================================================
local fsSupported = (type(writefile) == "function" and type(readfile) == "function")
local logStatusText = fsSupported and ("Log: ready (" .. CONFIG.LOG_FILE .. ")") or "Log: memory/clipboard only"
local loggedRoundsCount = 0
local inMemoryRounds = {}
local activeRound = nil

local function getCurrentLevelNum()
	local ok, txt = pcall(function()
		return MS.HudScreen.Top.Level.Text
	end)
	if ok and type(txt) == "string" then
		return tonumber(txt:match("%d+")) or 0
	end
	return 0
end

local function readKillerNameFromUI()
	local ok, found = pcall(function()
		for _, desc in ipairs(MS:GetDescendants()) do
			if desc:IsA("TextLabel") and desc.Visible then
				local txt = desc.Text
				if type(txt) == "string" and txt:find("cut your head") then
					local name = txt:match("^%s*(.-)%s+cut your head")
					if name and name ~= "" then
						return name
					end
				end
			end
		end
		return nil
	end)
	return ok and found or nil
end

local function loadStoredLogStore()
	local store = {
		schemaVersion = "1.1",
		scriptVersion = CONFIG.SCRIPT_VERSION,
		rounds = inMemoryRounds,
	}
	if fsSupported then
		local okExists, exists = pcall(function()
			return type(isfile) == "function" and isfile(CONFIG.LOG_FILE)
		end)
		if okExists and exists then
			local okRead, raw = pcall(readfile, CONFIG.LOG_FILE)
			if okRead and type(raw) == "string" and #raw > 2 then
				local okDec, parsed = pcall(function()
					return HttpService:JSONDecode(raw)
				end)
				if okDec and type(parsed) == "table" and type(parsed.rounds) == "table" then
					store = parsed
					store.scriptVersion = CONFIG.SCRIPT_VERSION
					inMemoryRounds = store.rounds
				end
			end
		end
	end
	loggedRoundsCount = #store.rounds
	return store
end

local function persistLogStore(store)
	while #store.rounds > CONFIG.MAX_STORED_ROUNDS do
		table.remove(store.rounds, 1)
	end
	inMemoryRounds = store.rounds
	loggedRoundsCount = #store.rounds

	if not fsSupported then
		logStatusText = ("Rounds: %d (memory — tap Copy JSON)"):format(loggedRoundsCount)
		return false
	end

	local okSave = pcall(function()
		if type(isfolder) == "function" and type(makefolder) == "function" then
			if not isfolder(CONFIG.LOG_FOLDER) then
				makefolder(CONFIG.LOG_FOLDER)
			end
		end
		local encoded = HttpService:JSONEncode(store)
		writefile(CONFIG.LOG_FILE, encoded)
	end)

	if okSave then
		logStatusText = ("Rounds: %d | Saved to %s"):format(loggedRoundsCount, CONFIG.LOG_FILE)
		return true
	else
		logStatusText = ("Rounds: %d (write err — use Copy JSON)"):format(loggedRoundsCount)
		return false
	end
end

pcall(function()
	local st = loadStoredLogStore()
	if fsSupported then
		logStatusText = ("Rounds: %d | File: %s"):format(#st.rounds, CONFIG.LOG_FILE)
	end
end)

local function beginNewRound(me)
	local now = os.clock()
	local ex = readExactCubeValue(me, true)
	local stSz = getStableSizeX(me, now)
	activeRound = {
		startedClock = now,
		startedIso = os.date("!%Y-%m-%dT%H:%M:%SZ"),
		snakeModel = me.Parent,
		startSizeX = stSz,
		peakSizeX = me.Size.X,
		peakStableSizeX = stSz,
		endSizeX = stSz,
		startVal = ex,
		peakVal = ex or 0,
		endVal = ex,
		startLevel = getCurrentLevelNum(),
		endLevel = getCurrentLevelNum(),
		lastSampleT = 0,
		lastStepClock = now,
		lastPos = { x = me.Position.X, z = me.Position.Z },
		lastArena = nil,
		lastThreats = {},
		replay = {},
		stats = {
			huntingSec = 0,
			farmingSec = 0,
			ringEvadeSec = 0,
			emergencySec = 0,
			turningSec = 0,
			cruisingSec = 0,
			antiCircleSec = 0,
			antiCircleCount = 0,
			stalledDrops = 0,
			estimatedKills = 0,
			diceSec = 0,
			giftSec = 0,
			powerupSec = 0,
			kingSec = 0,
			climbSec = 0,
			diceLocks = 0,
			giftLocks = 0,
			powerupLocks = 0,
			rivalLocks = 0,
			snakeLocks = 0,
			cubeLocks = 0,
			maxSpeedObserved = 0,
			maxThreatSpeedObserved = 0,
		},
		prevTargetPart = nil,
		prevTargetWasSnake = false,
		prevTargetDist = 1e9,
		prevTargetSz = 0,
		prevTargetPos = nil,
		stateSnapshot = nil,
	}
end

local function recordRoundTick(me, myStableSz, modeName, wantBoost, escDir, target, targetDist, arena, threatHeads, threatSnakes)
	if not activeRound then
		return
	end
	local now = os.clock()
	local dt = math.clamp(now - activeRound.lastStepClock, 0, 0.25)
	activeRound.lastStepClock = now

	local rawSx = me.Size.X
	local ex = readExactCubeValue(me, true)
	activeRound.endSizeX = myStableSz
	if rawSx > activeRound.peakSizeX then
		activeRound.peakSizeX = rawSx
	end
	if myStableSz > activeRound.peakStableSizeX then
		activeRound.peakStableSizeX = myStableSz
	end
	if ex then
		activeRound.endVal = ex
		if ex > activeRound.peakVal then
			activeRound.peakVal = ex
		end
	end
	activeRound.lastPos = { x = me.Position.X, z = me.Position.Z }
	if arena then
		activeRound.lastArena = arena
	end

	local st = activeRound.stats
	if mySpeed > st.maxSpeedObserved then
		st.maxSpeedObserved = mySpeed
	end
	for _, th in ipairs(threatHeads) do
		if th.spd > st.maxThreatSpeedObserved then
			st.maxThreatSpeedObserved = th.spd
		end
	end

	if modeName == "EMERGENCY" then
		st.emergencySec = st.emergencySec + dt
	elseif modeName == "JUKE-2X" or modeName == "PINCER-EVADE" or modeName == "RING-EVADE" or modeName == "JUKING" then
		st.ringEvadeSec = st.ringEvadeSec + dt
	elseif modeName == "ANTI-CIRCLE" then
		st.antiCircleSec = st.antiCircleSec + dt
	elseif modeName == "TURN" then
		st.turningSec = st.turningSec + dt
	elseif modeName == "DICE" then
		st.diceSec = st.diceSec + dt
	elseif modeName == "GIFT" then
		st.giftSec = st.giftSec + dt
	elseif modeName == "POWERUP" then
		st.powerupSec = st.powerupSec + dt
	elseif modeName == "HUNT" then
		st.huntingSec = st.huntingSec + dt
	elseif modeName == "CUBE" then
		st.farmingSec = st.farmingSec + dt
	else
		st.cruisingSec = st.cruisingSec + dt
	end
	if currentStrategyMode == "KING" then
		st.kingSec = st.kingSec + dt
	else
		st.climbSec = st.climbSec + dt
	end

	-- Capture one-time scalar snapshot of genv.MERGE_STATE so we can diagnose speed/boost mechanics
	if not activeRound.stateSnapshot and type(genv.MERGE_STATE) == "table" then
		local snap = {}
		for k, v in pairs(genv.MERGE_STATE) do
			if type(v) == "number" then
				snap[tostring(k)] = round2(v)
			elseif type(v) == "boolean" or type(v) == "string" then
				snap[tostring(k)] = v
			end
		end
		activeRound.stateSnapshot = snap
	end

	-- Detect target switches & pooled snake kills (Parent==nil, Y<-400, size reset, or >80 stud respawn jump)
	local function partWasEatenOrPooled(p, prevSz, prevPos)
		if not p or not p.Parent then
			return true
		end
		local okP, pos = pcall(function() return p.Position end)
		if not okP or pos.Y < -400 then
			return true
		end
		if prevSz and prevSz > 1 and p.Size.X < prevSz * 0.72 then
			return true
		end
		if prevPos and (flat(pos - prevPos)).Magnitude > 85 then
			return true
		end
		return false
	end

	if target ~= activeRound.prevTargetPart then
		local prevP = activeRound.prevTargetPart
		local atePrev = prevP and activeRound.prevTargetDist < 55
			and partWasEatenOrPooled(prevP, activeRound.prevTargetSz, activeRound.prevTargetPos)
		if activeRound.prevTargetWasSnake and atePrev then
			st.estimatedKills = st.estimatedKills + 1
		end
		if target then
			if currentTargetKind == "dice" then
				st.diceLocks = st.diceLocks + 1
			elseif currentTargetKind == "gift" then
				st.giftLocks = st.giftLocks + 1
			elseif currentTargetKind == "powerup" then
				st.powerupLocks = st.powerupLocks + 1
			elseif currentTargetRivalRank >= 2 and currentTargetRivalRank <= 4 then
				st.rivalLocks = st.rivalLocks + 1
			elseif currentTargetIsSnake then
				st.snakeLocks = st.snakeLocks + 1
			else
				st.cubeLocks = st.cubeLocks + 1
			end
			if atePrev then
				trailBuf = {}
			end
		end
		activeRound.prevTargetPart = target
		activeRound.prevTargetWasSnake = currentTargetIsSnake
	end
	activeRound.prevTargetDist = targetDist or 1e9
	if target and target.Parent then
		activeRound.prevTargetSz = target.Size.X
		activeRound.prevTargetPos = target.Position
	else
		activeRound.prevTargetSz = 0
		activeRound.prevTargetPos = nil
	end

	if now - activeRound.lastSampleT < 0.25 then
		return
	end
	activeRound.lastSampleT = now

	local sortedTh = {}
	for _, th in ipairs(threatHeads) do
		if th.gap < 340 then
			sortedTh[#sortedTh + 1] = th
		end
	end
	table.sort(sortedTh, function(a, b)
		return a.gap < b.gap
	end)

	local topThreats = {}
	for i = 1, math.min(2, #sortedTh) do
		local th = sortedTh[i]
		topThreats[#topThreats + 1] = {
			x = round1(th.x),
			z = round1(th.z),
			vx = round1(th.vx),
			vz = round1(th.vz),
			spd = round1(th.spd),
			sz = round2(th.sz),
			val = th.exact and formatShort(th.exact) or nil,
			gap = round1(th.gap),
			effGap = round1(th.effGap),
			closing = round1(th.closing),
		}
	end
	activeRound.lastThreats = topThreats

	local minBodyGap = 999
	for _, sn in ipairs(threatSnakes) do
		if sn.minGap < minBodyGap then
			minBodyGap = sn.minGap
		end
	end

	local fwdWall = arena and wallClearanceLong(
		genv.MERGE_WORLD,
		me.Position.X,
		me.Position.Z,
		currentHeading and currentHeading.X or 1,
		currentHeading and currentHeading.Z or 0,
		myStableSz * 0.5 + 1.5,
		260
	) or 260

	local mState = genv.MERGE_STATE
	local frame = {
		clock = now,
		x = round1(me.Position.X),
		z = round1(me.Position.Z),
		hx = currentHeading and round2(currentHeading.X) or 0,
		hz = currentHeading and round2(currentHeading.Z) or 0,
		spd = round1(mySpeed),
		sz = round2(myStableSz),
		rawSz = round2(rawSx),
		val = ex and formatShort(ex) or nil,
		mode = modeName,
		boost = wantBoost == true,
		stBoost = mState and (mState.boosting == true) or nil,
		stFuel = mState and type(mState.boost) == "number" and round2(mState.boost) or nil,
		escDeg = escDir and math.floor(math.deg(math.atan2(escDir.Z, escDir.X)) + 0.5) or nil,
		wallMin = arena and round1(arena.minWall) or -1,
		localWall = arena and round1(arena.minLocalWall) or -1,
		fwdWall = round1(fwdWall),
		cornerRoom = arena and round1(arena.cornerRoom) or -1,
		tKind = currentTargetKind,
		tDist = targetDist and round1(targetDist) or nil,
		bodyGap = minBodyGap < 900 and round1(minBodyGap) or nil,
		threats = topThreats,
	}

	local rep = activeRound.replay
	rep[#rep + 1] = frame
	if #rep > CONFIG.REPLAY_BUFFER_LEN then
		table.remove(rep, 1)
	end
end

local function finalizeAndSaveRound(reason, forceImmediate)
	if not activeRound then
		return nil
	end
	local r = activeRound
	activeRound = nil

	local endClock = os.clock()
	local duration = endClock - r.startedClock
	if not forceImmediate and duration < 3 then
		return nil
	end

	local killerName = nil
	if reason == "killed" and not forceImmediate then
		for _ = 1, 5 do
			killerName = readKillerNameFromUI()
			if killerName then
				break
			end
			task.wait(0.1)
		end
	else
		killerName = readKillerNameFromUI()
	end

	local killerThreat = r.lastThreats and r.lastThreats[1] or nil
	local endLvl = getCurrentLevelNum()

	local replayOut = {}
	for _, fr in ipairs(r.replay) do
		local copy = {}
		for k, v in pairs(fr) do
			if k ~= "clock" then
				copy[k] = v
			end
		end
		copy.t = round2(fr.clock - endClock)
		replayOut[#replayOut + 1] = copy
	end

	local arenaSnap = nil
	if trueBounds.valid then
		arenaSnap = {
			minX = round1(trueBounds.minX),
			maxX = round1(trueBounds.maxX),
			minZ = round1(trueBounds.minZ),
			maxZ = round1(trueBounds.maxZ),
		}
	end

	local st = r.stats
	local store = loadStoredLogStore()
	local nextId = (#store.rounds > 0 and (store.rounds[#store.rounds].roundId or #store.rounds) or 0) + 1

	local record = {
		roundId = nextId,
		scriptVersion = CONFIG.SCRIPT_VERSION,
		startedAt = r.startedIso,
		endedAt = os.date("!%Y-%m-%dT%H:%M:%SZ"),
		durationSec = round1(duration),
		startSizeX = round2(r.startSizeX),
		peakSizeX = round2(r.peakSizeX),
		peakStableSizeX = round2(r.peakStableSizeX),
		endSizeX = round2(r.endSizeX),
		peakVal = r.peakVal > 0 and r.peakVal or nil,
		peakValText = r.peakVal > 0 and formatShort(r.peakVal) or ("sz " .. round2(r.peakStableSizeX)),
		startLevel = r.startLevel,
		endLevel = endLvl,
		death = {
			reason = reason or "ended",
			killerName = killerName,
			killerSizeX = killerThreat and killerThreat.sz or nil,
			killerValText = killerThreat and killerThreat.val or nil,
			killerGapLastFrame = killerThreat and killerThreat.gap or nil,
			killerSpeedLastFrame = killerThreat and killerThreat.spd or nil,
			pos = { x = round1(r.lastPos.x), z = round1(r.lastPos.z) },
			outerWallDist = r.lastArena and round1(r.lastArena.minWall) or nil,
			localWallDist = r.lastArena and round1(r.lastArena.minLocalWall) or nil,
			cornerRoom = r.lastArena and round1(r.lastArena.cornerRoom) or nil,
			arenaBounds = arenaSnap,
		},
		settings = {
			smartAutoPlay = godFarm,
			targetDice = targetDice,
			targetPowerups = targetPowerups,
			targetGifts = targetGifts,
			smartLeaderboardStrategy = smartLeaderboardStrategy,
			powerupRadius = powerupRadius,
			huntSnakes = huntSnakes,
			snipeBigTails = snipeBigTails,
			alwaysBoostSmart = alwaysBoostSmart,
			smartTurnBrake = smartTurnBrake,
			antiCornerRing = antiCornerRing,
			avoidCornerTraps = avoidCornerTraps,
			snakeAggression = snakeAggression,
			sizePriority = sizePriority,
			fleeRadius = fleeRadius,
			scanRadius = scanRadius,
		},
		stats = {
			huntingSec = round1(st.huntingSec),
			farmingSec = round1(st.farmingSec),
			ringEvadeSec = round1(st.ringEvadeSec),
			emergencySec = round1(st.emergencySec),
			turningSec = round1(st.turningSec),
			cruisingSec = round1(st.cruisingSec),
			antiCircleSec = round1(st.antiCircleSec),
			antiCircleCount = st.antiCircleCount,
			stalledDrops = st.stalledDrops,
			estimatedKills = st.estimatedKills,
			diceSec = round1(st.diceSec),
			giftSec = round1(st.giftSec),
			powerupSec = round1(st.powerupSec),
			kingSec = round1(st.kingSec),
			climbSec = round1(st.climbSec),
			diceLocks = st.diceLocks,
			giftLocks = st.giftLocks,
			powerupLocks = st.powerupLocks,
			rivalLocks = st.rivalLocks,
			finalRank = currentLeaderboardRank,
			snakeLocks = st.snakeLocks,
			cubeLocks = st.cubeLocks,
			maxSpeedObserved = round1(st.maxSpeedObserved),
			maxThreatSpeedObserved = round1(st.maxThreatSpeedObserved),
			exactValueRatio = round2(lastExactRatio),
		},
		stateSnapshot = r.stateSnapshot,
		discoveredPickups = discoveredPickupsList,
		deathReplay = replayOut,
	}

	store.rounds[#store.rounds + 1] = record
	local savedToFile = persistLogStore(store)

	N(
		"Round #" .. nextId .. " Logged",
		("%s | %.0fs%s | %s"):format(
			record.peakValText,
			duration,
			killerName and (" | Killed by " .. killerName) or "",
			savedToFile and CONFIG.LOG_FILE or "saved in memory"
		)
	)
	return record
end

-- =========================================================
-- FIX #1: UNFROZEN REAL-TIME VELOCITY TRACKER (Works at 30, 60, 120 & 1000 FPS!)
-- Never overwrites prev.t/prev.x until dt >= 0.045s (~22 Hz clean sampling window!)
-- =========================================================
local function updateSegmentVelocity(p, now)
	local pp = p.Position
	local px, pz = pp.X, pp.Z
	local prev = segVelCache[p]
	if not prev then
		segVelCache[p] = { x = px, z = pz, vx = 0, vz = 0, t = now, samples = 1 }
		return px, pz, 0, 0
	end

	local dt = now - prev.t
	-- CRITICAL FIX: Do NOT overwrite prev when dt < 0.045s! Wait for a clean window so high FPS never freezes velocity!
	if dt < 0.045 then
		if (prev.samples or 1) < 2 then
			return px, pz, 0, 0
		end
		return px, pz, prev.vx, prev.vz
	end

	local vx, vz, samples = 0, 0, 1
	local jumpDist = math.sqrt((px - prev.x) ^ 2 + (pz - prev.z) ^ 2)
	local maxJump = math.max(55, dt * 320)
	if dt < 0.55 and jumpDist <= maxJump then
		local ivx = (px - prev.x) / dt
		local ivz = (pz - prev.z) / dt
		local spd = math.sqrt(ivx * ivx + ivz * ivz)
		if spd <= 280 then
			samples = math.min((prev.samples or 1) + 1, 10)
			if samples >= 2 then
				-- Responsive smoothing (65% new, 35% previous) so sudden speed surges & turns register in < 0.1s!
				vx = prev.vx * 0.35 + ivx * 0.65
				vz = prev.vz * 0.35 + ivz * 0.65
			else
				vx, vz = ivx, ivz
			end
		end
	end

	segVelCache[p] = { x = px, z = pz, vx = vx, vz = vz, t = now, samples = samples }
	if samples < 2 then
		return px, pz, 0, 0
	end
	return px, pz, vx, vz
end

local function getMyNeckSegments(me)
	local neck = {}
	local snakeModel = me and me.Parent
	if not snakeModel then
		return neck
	end
	local others = {}
	for _, p in ipairs(snakeModel:GetChildren()) do
		if p ~= me and p:IsA("MeshPart") and p.Position.Y > -500 then
			others[#others + 1] = p
		end
	end
	table.sort(others, function(a, b)
		return a.Size.X > b.Size.X
	end)
	for i = 1, math.min(2, #others) do
		local p = others[i]
		neck[#neck + 1] = { x = p.Position.X, z = p.Position.Z, half = p.Size.X * 0.5 }
	end
	return neck
end

-- =========================================================
-- FIX #2 & #3: MERGE-POP IMMUNE & LATENCY-AWARE SNAKE CLASSIFIER
-- =========================================================
local function analyzeSnakes(me, myStableSz)
	local v = view()
	if not v then
		isFleeingState = false
		lastFleeDir = nil
		orbitSign = 0
		jukeSide = 0
		jukeUntil = 0
		return {}, {}, {}, false, 1e9, 0
	end

	local now = os.clock()
	local mp = me.Position
	local mpX, mpZ = mp.X, mp.Z
	-- Always use our STABLE (non-popped) size when deciding who can kill us!
	local mySize = myStableSz or getStableSizeX(me, now)
	local myHalf = mySize * 0.5
	local myExact = readExactCubeValue(me, true)
	local myNeck = getMyNeckSegments(me)

	local megaScale = math.max(0, mySize - 6.5) * 3.8
	local effBaseFlee = fleeRadius + megaScale
	local hardMaxTriggerGap = effBaseFlee + 115
	local hardMaxConeGap = effBaseFlee + 105

	-- Slight safety margin so merge-pop jitter never misclassifies an equal/bigger snake as prey
	local threatSizeFloor = mySize * 0.995
	local preySizeCeiling = mySize * 0.988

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
					local pStableSz = getStableSizeX(p, now)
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
						sz = pStableSz,
						rawSz = pSize,
						half = pHalf,
						exact = pExact,
						isThreat = false,
					}
					segs[#segs + 1] = entry
					if pStableSz > headSize then
						headSize = pStableSz
						headEntry = entry
					end
				end
			end

			if headEntry and #segs > 0 then
				if not headEntry.exact then
					headEntry.exact = readExactCubeValue(headEntry.part, true)
				end

				-- FIX #3: Key latch on head Part (not recycled Snake model), ONLY refresh from REAL threat size,
				-- and immediately clear if snake respawned small (< 85% of our size)!
				local headKey = headEntry.part
				local latch = threatLatchCache[headKey]
				if latch and headEntry.sz < mySize * 0.85 then
					threatLatchCache[headKey] = nil
					latch = nil
				end
				local latchedAsThreat = false
				if latch and now < latch.untilT then
					if myExact and latch.threatExact then
						latchedAsThreat = latch.threatExact >= myExact
					else
						latchedAsThreat = latch.threatSize >= threatSizeFloor
					end
				end

				local threatBodySegs = {}
				local snakeHasThreat = false
				local snakeMinGap = 1e9

				for _, seg in ipairs(segs) do
					local isHead = (seg == headEntry)
					local rawIsThreat
					if myExact and seg.exact then
						rawIsThreat = seg.exact >= myExact
					else
						rawIsThreat = seg.sz >= threatSizeFloor
					end
					local isThreatSeg = rawIsThreat or (isHead and latchedAsThreat)
					seg.isThreat = isThreatSeg

					if isThreatSeg then
						snakeHasThreat = true
						-- ONLY refresh latch when rawIsThreat is genuinely true (never self-refresh from latchedAsThreat!)
						if isHead and rawIsThreat then
							threatLatchCache[headKey] = {
								untilT = now + 0.85,
								threatSize = seg.sz,
								threatExact = seg.exact,
							}
						end

						local dx, dz = mpX - seg.x, mpZ - seg.z
						local dist = math.sqrt(dx * dx + dz * dz)
						local gap = dist - (myHalf + seg.half)

						-- Include server latency lead + predictive lead (0.22s + 0.55s = 0.77s for heads!)
						local lead = isHead and (CONFIG.SERVER_LATENCY_LEAD + 0.55) or (CONFIG.SERVER_LATENCY_LEAD + 0.15)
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
							local giantBonus = sizeRatio > 1.06 and math.min(55, (sizeRatio - 1.0) * 95) or 0
							local speedBonus = seg.spd > mySpeed * 1.08 and math.min(45, (seg.spd - mySpeed) * 0.65) or 0
							local closingBonus = math.clamp(closingSpeed * 0.65, 0, 90)
							local triggerGap = effBaseFlee + giantBonus + speedBonus + closingBonus

							local inForwardCone = false
							if seg.spd > 18 and closingSpeed > 12 and gap <= hardMaxConeGap then
								local endX, endZ = seg.x + seg.vx * 1.50, seg.z + seg.vz * 1.50
								local coneDist, coneT = pointToSegDistXZ(seg.x, seg.z, endX, endZ, mpX, mpZ)
								if coneT > 0.02 and coneDist < (myHalf + seg.half + 58) then
									inForwardCone = true
								end
							end

							local neckDanger = false
							if gap <= hardMaxTriggerGap then
								for _, ns in ipairs(myNeck) do
									local ng1 = math.sqrt((ns.x - seg.x) ^ 2 + (ns.z - seg.z) ^ 2) - (ns.half + seg.half)
									local ng2 = math.sqrt((ns.x - fx) ^ 2 + (ns.z - fz) ^ 2) - (ns.half + seg.half)
									if math.min(ng1, ng2) < (34 + myHalf * 0.6) then
										neckDanger = true
										break
									end
								end
							end

							seg.triggerGap = math.min(triggerGap, hardMaxTriggerGap)
							seg.ux = seg.spd > 5 and (seg.vx / seg.spd) or 0
							seg.uz = seg.spd > 5 and (seg.vz / seg.spd) or 0
							threatHeads[#threatHeads + 1] = seg

							if gap <= hardMaxTriggerGap and (effGap < triggerGap or inForwardCone or neckDanger) then
								rawDanger = true
								clearOfDanger = false
								activeThreatCount = activeThreatCount + 1
							elseif gap <= hardMaxTriggerGap + 24 and (effGap < triggerGap + 24 or inForwardCone) then
								clearOfDanger = false
							end
						else
							local bodyTrigger = math.min(effBaseFlee * 0.58, 86) + math.clamp(closingSpeed * 0.25, 0, 26)
							threatBodySegs[#threatBodySegs + 1] = seg
							if gap <= 115 and effGap < bodyTrigger then
								rawDanger = true
								clearOfDanger = false
							elseif gap <= 132 and effGap < bodyTrigger + 18 then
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

				-- Only classify as prey if NOT latched as threat and strictly smaller than our STABLE size
				local snakeIsPrey = false
				if not headEntry.isThreat and not latchedAsThreat then
					if myExact and headEntry.exact then
						snakeIsPrey = headEntry.exact < myExact
					else
						snakeIsPrey = headSize < preySizeCeiling
					end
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

	if closestRealGap > hardMaxTriggerGap + 26 then
		isFleeingState = false
		lastFleeDir = nil
		orbitSign = 0
		jukeSide = 0
		jukeUntil = 0
		fleeLockUntil = 0
	elseif rawDanger then
		isFleeingState = true
		fleeLockUntil = math.max(fleeLockUntil, now + 0.35)
	elseif isFleeingState and clearOfDanger and now >= fleeLockUntil then
		isFleeingState = false
		lastFleeDir = nil
		orbitSign = 0
		jukeSide = 0
		jukeUntil = 0
	end

	return threatSnakes, threatHeads, preySnakes, isFleeingState, closestRealGap, activeThreatCount
end

-- =========================================================
-- FIX #1, #2, #4: COLLISION-BREAK ROLLOUT + ANTI-MOUTH GUARDRAIL + 2x-SPEED JUKE
-- =========================================================
local function pickBestEscapeDirRollout(me, myStableSz, threatSnakes, threatHeads, arena)
	local now = os.clock()
	local w = genv.MERGE_WORLD
	local mp = me.Position
	local mpX, mpZ = mp.X, mp.Z
	local mySize = myStableSz or me.Size.X
	local myHalf = mySize * 0.5 + 1.8
	arena = arena or getArenaGeometry(w, mpX, mpZ, myHalf, me)

	local megaScale = math.max(0, mySize - 6.5) * 3.8
	local effBaseFlee = fleeRadius + megaScale
	local latLead = CONFIG.SERVER_LATENCY_LEAD

	local simSpeed = math.clamp(mySpeed, 28, 250)

	local activeHeads = {}
	local primaryHead = nil
	local primaryGap = 1e9
	local awayX, awayZ = 0, 0
	local closeThreatCount = 0
	local fasterPursuerClose = false

	for _, th in ipairs(threatHeads) do
		if th.gap < effBaseFlee + 185 then
			local srvX = th.x + th.vx * latLead
			local srvZ = th.z + th.vz * latLead
			activeHeads[#activeHeads + 1] = {
				x = srvX,
				z = srvZ,
				rawX = th.x,
				rawZ = th.z,
				vx = th.vx,
				vz = th.vz,
				spd = th.spd,
				ang = th.spd > 5 and math.atan2(th.vz, th.vx) or math.atan2(mpZ - srvZ, mpX - srvX),
				half = th.half,
				gap = th.gap,
				closing = th.closing,
			}

			if th.gap < primaryGap then
				primaryGap = th.gap
				primaryHead = th
			end

			local dx, dz = mpX - srvX, mpZ - srvZ
			local d = math.sqrt(dx * dx + dz * dz)
			if d > 0.1 then
				local g = math.max(12, d - (myHalf + th.half))
				local fasterMult = (th.spd > simSpeed * 1.08) and 1.65 or 1.0
				local wt = fasterMult / (g * g)
				awayX = awayX + (dx / d) * wt
				awayZ = awayZ + (dz / d) * wt
				if th.gap < effBaseFlee + 85 then
					closeThreatCount = closeThreatCount + 1
				end
				if th.spd > simSpeed * 1.18 and th.gap < 150 then
					fasterPursuerClose = true
				end
			end
		end
	end

	local closeBodies = {}
	for _, sn in ipairs(threatSnakes) do
		if sn.minGap < effBaseFlee + 135 then
			for _, b in ipairs(sn.bodySegs) do
				local bdx, bdz = b.x - mpX, b.z - mpZ
				if (bdx * bdx + bdz * bdz) < (250 * 250) then
					closeBodies[#closeBodies + 1] = b
				end
			end
		end
	end

	local awayMag = math.sqrt(awayX * awayX + awayZ * awayZ)
	local awayUX = awayMag > 1e-9 and (awayX / awayMag) or (arena.openMag > 1 and arena.openUX or 1)
	local awayUZ = awayMag > 1e-9 and (awayZ / awayMag) or (arena.openMag > 1 and arena.openUZ or 0)

	local macroUX, macroUZ = awayUX, awayUZ
	local isPincer = closeThreatCount >= 2

	-- Dedicated 2x-speed perpendicular juke (stops running straight away from 95-105 studs/s pursuers!)
	if fasterPursuerClose and (not isPincer) and primaryHead and primaryHead.spd > 15 then
		local kUX, kUZ = primaryHead.vx / primaryHead.spd, primaryHead.vz / primaryHead.spd
		local kmX, kmZ = mpX - primaryHead.x, mpZ - primaryHead.z
		local latOff = kUX * kmZ - kUZ * kmX
		local lx, lz = -kUZ, kUX
		local rxP, rzP = kUZ, -kUX

		-- Commit cleanly to one perpendicular side for 0.45s so we never chatter left/right!
		if jukeSide == 0 or now >= jukeUntil then
			if math.abs(latOff) > 12 then
				jukeSide = latOff > 0 and 1 or -1
			else
				local toCX, toCZ = arena.cx - mpX, arena.cz - mpZ
				jukeSide = (lx * toCX + lz * toCZ) >= (rxP * toCX + rzP * toCZ) and 1 or -1
			end
			jukeUntil = now + 0.45
		end

		local px, pz = jukeSide == 1 and lx or rxP, jukeSide == 1 and lz or rzP
		local jx, jz
		if primaryHead.gap <= 85 then
			-- Sharp 105-110 deg cut sideways/slightly back past killer's nose (never straight into mouth!)
			jx = px * 0.94 - kUX * 0.34
			jz = pz * 0.94 - kUZ * 0.34
		else
			-- Wide 60-75 deg arc away + sideways to force killer to curve early
			jx = awayUX * 0.45 + px * 0.89
			jz = awayUZ * 0.45 + pz * 0.89
		end
		local jm = math.sqrt(jx * jx + jz * jz)
		if jm > 0.01 then
			macroUX, macroUZ = jx / jm, jz / jm
		end
	elseif antiCornerRing and (arena.outerWallPressure > 0.15 or (not isPincer and arena.minWall < 260)) then
		local rxC, rzC = mpX - arena.cx, mpZ - arena.cz
		local rLen = math.sqrt(rxC * rxC + rzC * rzC)
		local rOpt = math.min(arena.hx, arena.hz) * 0.54
		if rLen > 28 then
			local rUX, rUZ = rxC / rLen, rzC / rLen
			local ccwX, ccwZ = -rUZ, rUX
			local cwX, cwZ = rUZ, -rUX

			local hx = currentHeading and currentHeading.X or awayUX
			local hz = currentHeading and currentHeading.Z or awayUZ

			local ccwScore = (ccwX * awayUX + ccwZ * awayUZ) + 0.25 * (ccwX * hx + ccwZ * hz)
			local cwScore = (cwX * awayUX + cwZ * awayUZ) + 0.25 * (cwX * hx + cwZ * hz)
			if orbitSign == 1 then
				ccwScore = ccwScore + 0.20
			elseif orbitSign == -1 then
				cwScore = cwScore + 0.20
			end

			local tanX, tanZ
			if ccwScore >= cwScore then
				tanX, tanZ = ccwX, ccwZ
				orbitSign = 1
			else
				tanX, tanZ = cwX, cwZ
				orbitSign = -1
			end

			local radPull = math.clamp((rOpt - rLen) / 125, -0.88, 0.30)
			local ringX = tanX + rUX * radPull
			local ringZ = tanZ + rUZ * radPull
			local ringM = math.sqrt(ringX * ringX + ringZ * ringZ)
			if ringM > 0.01 then
				ringX, ringZ = ringX / ringM, ringZ / ringM
				local ringBlend = isPincer and math.clamp(arena.outerWallPressure * 0.75, 0, 0.75) or math.clamp(0.35 + arena.outerWallPressure * 0.55, 0.35, 0.90)
				local bx = awayUX * (1 - ringBlend) + ringX * ringBlend
				local bz = awayUZ * (1 - ringBlend) + ringZ * ringBlend
				local bm = math.sqrt(bx * bx + bz * bz)
				if bm > 0.01 then
					macroUX, macroUZ = bx / bm, bz / bm
				end
			end
		end
	end

	local myAng = currentHeading and math.atan2(currentHeading.Z, currentHeading.X) or math.atan2(macroUZ, macroUX)
	-- Calibrated to actual Merge.io turn rates measured in rounds_2.json (7.7-11.9 rad/s)!
	local myTurnRate = math.clamp(8.2 - math.max(0, mySize - 6.0) * 0.14, 5.5, 8.2)
	local threatTurnRate = 5.5
	local safeGapGate = (fasterPursuerClose and 24 or 34) + math.max(0, mySize - 6.5) * 1.0

	local safeBestScore = -1e18
	local safeBestDir = nil
	local fbBestScore = -1e18
	local fbBestDir = lastFleeDir or currentHeading or RAYS_24[1]

	local macroWeight = fasterPursuerClose and 1550 or (isPincer and 1450 or 1800)
	local overshootWeight = fasterPursuerClose and 1150 or 760

	for i = 1, 24 do
		local ray = RAYS_24[i]
		local rx, rz = ray.X, ray.Z
		local targetAng = math.atan2(rz, rx)

		local sx, sz, ca = mpX, mpZ, myAng
		local hitWall = false
		local hitThreat = false
		local timeToImpact = 1.05
		local minHeadGap = 1e9
		local minBodyGap = 1e9
		local endPrimaryGap = 1e9
		local endAlignSum = 0
		local endAlignCount = 0

		local thCount = #activeHeads
		local hxArr, hzArr, haArr = {}, {}, {}
		for k = 1, thCount do
			hxArr[k] = activeHeads[k].x
			hzArr[k] = activeHeads[k].z
			haArr[k] = activeHeads[k].ang
		end

		local prevT = 0
		for stepIdx = 1, 6 do
			local t = ROLLOUT_T[stepIdx]
			local dtS = t - prevT
			prevT = t

			local prevX, prevZ = sx, sz
			local diff = wrapAngle(targetAng - ca)
			ca = ca + math.clamp(diff, -myTurnRate * dtS, myTurnRate * dtS)
			sx = sx + math.cos(ca) * simSpeed * dtS
			sz = sz + math.sin(ca) * simSpeed * dtS

			local midX, midZ = (prevX + sx) * 0.5, (prevZ + sz) * 0.5
			if isPointBlocked(w, midX, midZ, myHalf + 2.5) or isPointBlocked(w, sx, sz, myHalf + 2.5) then
				hitWall = true
				timeToImpact = t
				break
			end

			local stepMinGap = 1e9
			for k = 1, thCount do
				local ah = activeHeads[k]
				local tSpd = ah.spd
				local tx, tz, ga = hxArr[k], hzArr[k], haArr[k]
				if tSpd > 8 then
					local desGA = math.atan2(sz - tz, sx - tx)
					local gDiff = wrapAngle(desGA - ga)
					ga = ga + math.clamp(gDiff, -threatTurnRate * dtS, threatTurnRate * dtS)
					tx = tx + math.cos(ga) * tSpd * dtS
					tz = tz + math.sin(ga) * tSpd * dtS
					hxArr[k], hzArr[k], haArr[k] = tx, tz, ga
				end

				local gh = math.sqrt((sx - tx) ^ 2 + (sz - tz) ^ 2) - (myHalf + ah.half)
				if gh < minHeadGap then
					minHeadGap = gh
				end
				if gh < stepMinGap then
					stepMinGap = gh
				end
			end

			for bIdx = 1, #closeBodies do
				local b = closeBodies[bIdx]
				local gb = math.sqrt((sx - b.x) ^ 2 + (sz - b.z) ^ 2) - (myHalf + b.half)
				if gb < minBodyGap then
					minBodyGap = gb
				end
				if gb < stepMinGap then
					stepMinGap = gb
				end
			end

			-- FIX #1 (CRITICAL): IMMEDIATELY ABORT ON THREAT COLLISION!
			-- Prevents suicidal 180-deg rays from ghosting through a killer's head for fake endGap/overshoot points!
			if stepMinGap <= 6 then
				hitThreat = true
				timeToImpact = t
				endPrimaryGap = stepMinGap
				break
			end

			if stepIdx == 6 then
				endPrimaryGap = stepMinGap
				for k = 1, thCount do
					local ah = activeHeads[k]
					if ah.spd > 15 then
						local ex, ez = sx - hxArr[k], sz - hzArr[k]
						local ed = math.sqrt(ex * ex + ez * ez)
						if ed > 0.1 then
							local gAlign = (ex / ed) * math.cos(haArr[k]) + (ez / ed) * math.sin(haArr[k])
							endAlignSum = endAlignSum + (1 - gAlign)
							endAlignCount = endAlignCount + 1
						end
					end
				end
			end
		end

		if not hitWall then
			local minGap = math.min(minHeadGap, minBodyGap)
			local macroDot = rx * macroUX + rz * macroUZ
			local avgOvershoot = endAlignCount > 0 and (endAlignSum / endAlignCount) or 0

			-- FIX #2 (CRITICAL): Hard anti-mouth guardrail! NEVER turn straight into a closing threat's mouth!
			local mouthPen = 0
			for k = 1, thCount do
				local ah = activeHeads[k]
				if ah.gap < 120 and ah.closing > 15 then
					local toThX, toThZ = ah.rawX - mpX, ah.rawZ - mpZ
					local td = math.sqrt(toThX * toThX + toThZ * toThZ)
					if td > 0.1 then
						local intoDot = rx * (toThX / td) + rz * (toThZ / td)
						if intoDot > 0.60 then -- Within ~53 deg of steering straight into killer's mouth!
							mouthPen = mouthPen - (intoDot - 0.60) * 18000
						end
					end
				end
			end

			-- Emergency fallback: strictly prefers non-colliding rays -> longest time-to-impact -> max minGap (ZERO ghost bonus!)
			local fbScore = (hitThreat and 0 or 8000)
				+ timeToImpact * 2400
				+ minGap * 120
				+ macroDot * 520
				+ mouthPen
			if not hitThreat then
				fbScore = fbScore + math.min(endPrimaryGap, 180) * 28 + avgOvershoot * 650
			end
			if lastFleeDir then
				fbScore = fbScore + (rx * lastFleeDir.X + rz * lastFleeDir.Z) * 180
			end
			if fbScore > fbBestScore then
				fbBestScore = fbScore
				fbBestDir = ray
			end

			if (not hitThreat) and minGap >= safeGapGate then
				local dwx = math.max(0, arena.hx - math.abs(sx - arena.cx))
				local dwz = math.max(0, arena.hz - math.abs(sz - arena.cz))
				local endMinWall = math.min(dwx, dwz)
				local fwdWall = wallClearanceLong(w, sx, sz, math.cos(ca), math.sin(ca), myHalf, 240)
				local flWall = wallClearanceLong(w, sx, sz, math.cos(ca + 0.78), math.sin(ca + 0.78), myHalf, 120)
				local frWall = wallClearanceLong(w, sx, sz, math.cos(ca - 0.78), math.sin(ca - 0.78), myHalf, 120)

				local score = mouthPen
				score = score + macroDot * macroWeight

				if endMinWall < 150 then
					score = score - (150 - endMinWall) * 48
				end
				if fwdWall < 120 then
					score = score - (120 - fwdWall) * 45
				end
				score = score + math.min(dwx, 230) * 5.0 + math.min(dwz, 230) * 5.0
				score = score + (flWall + frWall) * 3.5

				score = score + math.min(endPrimaryGap, 190) * 28
				score = score + math.min(minGap, 90) * 24
				score = score + avgOvershoot * overshootWeight

				-- FIX #4: Keep smooth continuity even during faster-pursuer jukes so we never chatter left-right!
				if lastFleeDir then
					score = score + (rx * lastFleeDir.X + rz * lastFleeDir.Z) * 185
				elseif currentHeading then
					score = score + (rx * currentHeading.X + rz * currentHeading.Z) * 50
				end

				if score > safeBestScore then
					safeBestScore = score
					safeBestDir = ray
				end
			end
		end
	end

	local chosen = safeBestDir or fbBestDir
	lastFleeDir = chosen
	local tag = (safeBestDir == nil) and "EMERGENCY"
		or (fasterPursuerClose and "JUKE-2X" or (isPincer and "PINCER-EVADE" or (antiCornerRing and "RING-EVADE" or "JUKING")))
	return chosen, tag
end

-- =========================================================
-- FAST 24-RAY SAFE STEERING FOR NORMAL FARMING / OBSTACLE CURVING
-- =========================================================
local function pickBestSafeDir(me, myStableSz, preferredDir, threatSnakes, threatHeads)
	local w = genv.MERGE_WORLD
	local mp = me.Position
	local mpX, mpZ = mp.X, mp.Z
	local myHalf = (myStableSz or me.Size.X) * 0.5 + 1.8
	local lookDist = math.max(58, mySpeed * 0.55)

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
		if clearD < 18 then
			score = score - 9000 + clearD * 100
		elseif clearD < lookDist then
			score = score - (lookDist - clearD) * 32
		else
			score = score + 220
		end
		score = score + openSpace * 1.5

		local speedEst = math.max(mySpeed, 45)
		local d1 = math.min(clearD, speedEst * 0.25, 24)
		local d2 = math.min(clearD, speedEst * 0.60, 48)
		local s1x, s1z = mpX + ray.X * d1, mpZ + ray.Z * d1
		local s2x, s2z = mpX + ray.X * d2, mpZ + ray.Z * d2

		for _, th in ipairs(threatHeads) do
			if th.gap < fleeRadius + 150 then
				local h1x, h1z = th.x + th.vx * 0.25, th.z + th.vz * 0.25
				local h2x, h2z = th.x + th.vx * 0.60, th.z + th.vz * 0.60
				local gNow = math.sqrt((s1x - th.x) ^ 2 + (s1z - th.z) ^ 2) - (myHalf + th.half)
				local gT1 = math.sqrt((s1x - h1x) ^ 2 + (s1z - h1z) ^ 2) - (myHalf + th.half)
				local gT2 = math.sqrt((s2x - h2x) ^ 2 + (s2z - h2z) ^ 2) - (myHalf + th.half)
				local minHeadGap = math.min(gNow, gT1, gT2)

				score = score + math.min(minHeadGap, 160) * 7
				if minHeadGap < fleeRadius + 25 then
					score = score - (fleeRadius + 25 - minHeadGap) * 16
				end
			end
		end

		for _, sn in ipairs(threatSnakes) do
			if sn.minGap < fleeRadius + 90 and #sn.bodySegs > 0 then
				local minBodyGap = 1e9
				for _, b in ipairs(sn.bodySegs) do
					local g1 = math.sqrt((s1x - b.x) ^ 2 + (s1z - b.z) ^ 2) - (myHalf + b.half)
					local g2 = math.sqrt((s2x - b.x) ^ 2 + (s2z - b.z) ^ 2) - (myHalf + b.half)
					local g = math.min(g1, g2)
					if g < minBodyGap then
						minBodyGap = g
					end
				end
				if minBodyGap < 48 then
					score = score - (48 - minBodyGap) * 48
				end
			end
		end

		if currentHeading then
			score = score + (ray.X * currentHeading.X + ray.Z * currentHeading.Z) * 45
		end
		if preferredDir then
			score = score + (ray.X * preferredDir.X + ray.Z * preferredDir.Z) * 680
		end

		if score > bestScore then
			bestScore = score
			bestDir = ray
		end
	end

	return bestDir
end

-- =========================================================
-- THREAT & CORNER-TRAP TARGET FILTERS
-- =========================================================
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
			if coneT > 0.02 and coneD < (myHalf + th.half + 52 + extraMargin * 0.4) then
				return true
			end
		end
	end
	for _, sn in ipairs(threatSnakes) do
		if sn.minGap < fleeRadius + 175 then
			for _, b in ipairs(sn.bodySegs) do
				local bm = 42 + myHalf + b.half + extraMargin * 0.3
				local bdx, bdz = x - b.x, z - b.z
				if (bdx * bdx + bdz * bdz) < (bm * bm) then
					return true
				end
			end
		end
	end
	return false
end

local function isTargetCornerTrap(x, z, arena, threatHeads)
	if not avoidCornerTraps or not arena or #threatHeads == 0 then
		return false
	end
	local dwx = math.max(0, arena.hx - math.abs(x - arena.cx))
	local dwz = math.max(0, arena.hz - math.abs(z - arena.cz))
	local targetMinWall = math.min(dwx, dwz)
	local targetCornerRoom = dwx + dwz
	if targetMinWall >= 120 and targetCornerRoom >= 270 then
		return false
	end
	local targetDistCenter = math.sqrt((x - arena.cx) ^ 2 + (z - arena.cz) ^ 2)
	for _, th in ipairs(threatHeads) do
		if th.gap < 300 then
			local thDistCenter = math.sqrt((th.x - arena.cx) ^ 2 + (th.z - arena.cz) ^ 2)
			local distThToTarget = math.sqrt((x - th.x) ^ 2 + (z - th.z) ^ 2)
			if distThToTarget < 250 and thDistCenter < targetDistCenter + 25 then
				return true
			end
		end
	end
	return false
end

local function segmentBlockedByThreat(mpX, mpZ, tx, tz, myHalf, threatSnakes, threatHeads)
	for _, th in ipairs(threatHeads) do
		if th.gap < fleeRadius + 200 then
			local margin = 48 + myHalf + th.half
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
				if t3 > 0.03 and d3 < margin + 14 then
					return true
				end
			end
		end
	end
	for _, sn in ipairs(threatSnakes) do
		if sn.minGap < fleeRadius + 140 then
			for _, b in ipairs(sn.bodySegs) do
				local margin = 34 + myHalf + b.half
				local db, tb = pointToSegDistXZ(mpX, mpZ, tx, tz, b.x, b.z)
				if tb > 0.03 and db < margin then
					return true
				end
			end
		end
	end
	return false
end

local function computeInterceptXZ(w, mpX, mpZ, myHalf, sx, sz, vx, vz, dist)
	if dist <= 28 then
		return sx, sz
	end
	local speed = math.max(mySpeed, 40)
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
-- FAST-GROWTH TARGETER (Corner-Safe + Anti-Hopping + Loot Vacuum)
-- =========================================================
local function scanTargets(me, myStableSz, radius, safe, threatSnakes, threatHeads, preySnakes, arena, isKingMode, myRank)
	local v = view()
	if not v then
		currentTargetKind = "none"
		currentTargetRoot = nil
		currentTargetRivalRank = 0
		return nil, nil, false, false, "Target: no view"
	end

	local now = os.clock()
	local w = genv.MERGE_WORLD
	local mp = me.Position
	local mpX, mpZ, mpY = mp.X, mp.Z, mp.Y
	local mySize = myStableSz or me.Size.X
	local myHalf = mySize * 0.5 + 1.4
	local myExact = readExactCubeValue(me, true)
	local maxEdibleCubeSize = mySize * 1.001
	local stratTag = isKingMode and "[KING #1]" or (myRank and myRank > 0 and ("[CLIMB #" .. myRank .. "]") or "[CLIMB]")
	arena = arena or ((safe and #threatHeads > 0) and getArenaGeometry(w, mpX, mpZ, myHalf, me) or nil)

	local diceList, giftList, powerupList = {}, {}, {}
	if targetDice or targetGifts or targetPowerups then
		diceList, giftList, powerupList = scanWorldPickups(me)
	end

	-- =========================================================
	-- PRIORITY #1: FREE WHITE DICE (DiceNormal) — Full Arena Range!
	-- =========================================================
	if targetDice and #diceList > 0 then
		local bestDice, bestDiceD = nil, 1e9
		for _, pk in ipairs(diceList) do
			local banUntil = unreachableTargets[pk.part] or unreachableTargets[pk.root]
			if not (banUntil and now < banUntil) then
				local d = math.sqrt((pk.x - mpX) ^ 2 + (pk.z - mpZ) ^ 2)
				local guarded = safe and #threatHeads > 0 and pointInThreatZone(pk.x, pk.z, myHalf, 4, threatSnakes, threatHeads)
				if not guarded and d < bestDiceD then
					bestDice = pk
					bestDiceD = d
				end
			end
		end
		if bestDice then
			currentTarget = bestDice.part
			currentTargetRoot = bestDice.root
			currentTargetIsSnake = false
			currentTargetKind = "dice"
			currentTargetRivalRank = 0
			local lbl = ("%s DICE [P1]: %s (d=%d)"):format(stratTag, bestDice.label, math.floor(bestDiceD))
			return bestDice.part, Vector3.new(bestDice.x, mpY, bestDice.z), true, false, lbl
		end
	end

	-- =========================================================
	-- PRIORITY #2: SMALL GIFTS — Strictly Rarest -> Least Rarest!
	-- =========================================================
	if targetGifts and #giftList > 0 then
		local bestGift = nil
		local bestRarity = -1
		local bestGiftD = 1e9
		for _, pk in ipairs(giftList) do
			local banUntil = unreachableTargets[pk.part] or unreachableTargets[pk.root]
			if not (banUntil and now < banUntil) then
				local d = math.sqrt((pk.x - mpX) ^ 2 + (pk.z - mpZ) ^ 2)
				if d <= giftRadius then
					local unsafe = safe
						and #threatHeads > 0
						and (
							pointInThreatZone(pk.x, pk.z, myHalf, 8, threatSnakes, threatHeads)
							or isTargetCornerTrap(pk.x, pk.z, arena, threatHeads)
							or segmentBlockedByThreat(mpX, mpZ, pk.x, pk.z, myHalf, threatSnakes, threatHeads)
						)
					if not unsafe then
						local r = pk.rarity or 2
						-- Small hysteresis only within the SAME rarity tier (so a rarer gift ALWAYS wins!)
						local effD = (pk.part == currentTarget) and (d * 0.80) or d
						if (r > bestRarity) or (r == bestRarity and effD < bestGiftD) then
							bestGift = pk
							bestRarity = r
							bestGiftD = effD
						end
					end
				end
			end
		end
		if bestGift then
			local realD = math.sqrt((bestGift.x - mpX) ^ 2 + (bestGift.z - mpZ) ^ 2)
			currentTarget = bestGift.part
			currentTargetRoot = bestGift.root
			currentTargetIsSnake = false
			currentTargetKind = "gift"
			currentTargetRivalRank = 0
			local lbl = ("%s GIFT [P2 %s]: %s (d=%d)"):format(stratTag, bestGift.rarityName or "?", bestGift.label, math.floor(realD))
			return bestGift.part, Vector3.new(bestGift.x, mpY, bestGift.z), true, false, lbl
		end
	end

	-- =========================================================
	-- KING MODE (#1 ON LEADERBOARD): HUNT #2 -> #3 -> #4 RIVALS FULL-MAP!
	-- (Immediately switches back to Climber Mode if anyone overtakes us!)
	-- =========================================================
	if isKingMode and huntSnakes and preySnakes then
		-- Quick check: if we just killed a huge rival and massive high-tier loot cubes are right beside us (< 95 studs),
		-- scoop them first so we don't leave giant Oc/Sp/Sx cubes behind!
		local lootCube, lootScore = nil, -1
		for _, c in ipairs(v:GetChildren()) do
			if c.Name == "Cube" and c:IsA("BasePart") then
				local banUntil = unreachableTargets[c]
				if not (banUntil and now < banUntil) then
					local cp = c.Position
					if cp.Y > -500 and cp.Y <= mpY + 18 and c.Size.X <= maxEdibleCubeSize and c.Size.X >= mySize * 0.72 then
						local d = math.sqrt((cp.X - mpX) ^ 2 + (cp.Z - mpZ) ^ 2)
						if d < 105 then
							if not (w and isSegmentBlockedByWall(w, mpX, mpZ, cp.X, cp.Z, myHalf, c.Size.X * 0.25)) then
								local sc = (c.Size.X * 100) / (d + 10)
								if sc > lootScore then
									lootScore = sc
									lootCube = c
								end
							end
						end
					end
				end
			end
		end
		if lootCube then
			local lcp = lootCube.Position
			local ld = math.sqrt((lcp.X - mpX) ^ 2 + (lcp.Z - mpZ) ^ 2)
			currentTarget = lootCube
			currentTargetRoot = nil
			currentTargetIsSnake = false
			currentTargetKind = "cube"
			currentTargetRivalRank = 0
			local lbl = ("%s LOOT CUBE: sz %.1f (d=%d)"):format(stratTag, lootCube.Size.X, math.floor(ld))
			return lootCube, Vector3.new(lcp.X, mpY, lcp.Z), true, false, lbl
		end

		-- Target top leaderboard rivals beneath us (#2, #3, #4, #5...) across the ENTIRE arena!
		local bestRival, bestRivalScore = nil, -1e18
		for _, sn in ipairs(preySnakes) do
			if sn.fullPrey and sn.rivalRank and sn.rivalRank <= 6 then
				local headSeg = nil
				for _, seg in ipairs(sn.segs) do
					if seg.part == sn.head then
						headSeg = seg
						break
					end
				end
				if headSeg then
					local banUntil = unreachableTargets[headSeg.part] or unreachableTargets[sn.model]
					if not (banUntil and now < banUntil) then
						local dx, dz = headSeg.x - mpX, headSeg.z - mpZ
						local d = math.sqrt(dx * dx + dz * dz)
						if d < 2200 then
							local aimX, aimZ = computeInterceptXZ(w, mpX, mpZ, myHalf, headSeg.x, headSeg.z, headSeg.vx, headSeg.vz, d)
							local unsafe = safe and #threatHeads > 0 and pointInThreatZone(aimX, aimZ, myHalf, 8, threatSnakes, threatHeads)
							if not unsafe then
								local rankWeight
								if sn.rivalRank == 2 then
									rankWeight = 16.0
								elseif sn.rivalRank == 3 then
									rankWeight = 9.5
								elseif sn.rivalRank == 4 then
									rankWeight = 5.5
								else
									rankWeight = 2.5
								end
								local ux = d > 0.01 and (dx / d) or 0
								local uz = d > 0.01 and (dz / d) or 0
								local receding = (headSeg.vx * ux) + (headSeg.vz * uz)
								local chasePen = (d > 140 and receding > 25) and (receding * 1.4) or 0
								local sc = (rankWeight * 1000) / (d + chasePen + 35)
								-- Strong commit hysteresis on active rival chase so we finish cutting #2!
								if headSeg.part == currentTarget then
									sc = sc * (d < 120 and 2.1 or 1.45)
								end
								if sc > bestRivalScore then
									bestRivalScore = sc
									bestRival = {
										part = headSeg.part,
										root = sn.model,
										rank = sn.rivalRank,
										aimX = aimX,
										aimZ = aimZ,
										d = d,
										sz = headSeg.sz,
										exact = sn.headExact,
										segCount = #sn.segs,
									}
								end
							end
						end
					end
				end
			end
		end

		if bestRival then
			currentTarget = bestRival.part
			currentTargetRoot = bestRival.root
			currentTargetIsSnake = true
			currentTargetKind = "snake_head"
			currentTargetRivalRank = bestRival.rank
			local valStr = bestRival.exact and formatShort(bestRival.exact) or ("sz " .. ("%.1f"):format(bestRival.sz))
			local lbl = ("%s HUNT #%d: %s (d=%d)"):format(stratTag, bestRival.rank, valStr, math.floor(bestRival.d))
			return bestRival.part, Vector3.new(bestRival.aimX, mpY, bestRival.aimZ), true, true, lbl
		end
	end

	-- =========================================================
	-- PRIORITY #3: POWERORBS (Shield, Speed, Boost, Magnet — below Dice & Small Gifts)
	-- =========================================================
	if targetPowerups and #powerupList > 0 then
		local bestPow, bestPowScore = nil, -1e18
		local bestPowD = 1e9
		for _, pk in ipairs(powerupList) do
			local banUntil = unreachableTargets[pk.part] or unreachableTargets[pk.root]
			if not (banUntil and now < banUntil) then
				local d = math.sqrt((pk.x - mpX) ^ 2 + (pk.z - mpZ) ^ 2)
				if d <= powerupRadius then
					local unsafe = safe
						and #threatHeads > 0
						and (
							pointInThreatZone(pk.x, pk.z, myHalf, 10, threatSnakes, threatHeads)
							or isTargetCornerTrap(pk.x, pk.z, arena, threatHeads)
							or segmentBlockedByThreat(mpX, mpZ, pk.x, pk.z, myHalf, threatSnakes, threatHeads)
						)
					if not unsafe then
						local low = pk.label:lower()
						local bonus = (low:find("shield") or low:find("speed") or low:find("boost") or low:find("x%d") or low:find("%d+x")) and 1.35 or 1.0
						local sc = (bonus * 1000) / (d + 15)
						if pk.part == currentTarget then
							sc = sc * 1.4
						end
						if sc > bestPowScore then
							bestPowScore = sc
							bestPow = pk
							bestPowD = d
						end
					end
				end
			end
		end
		if bestPow then
			currentTarget = bestPow.part
			currentTargetRoot = bestPow.root
			currentTargetIsSnake = false
			currentTargetKind = "powerup"
			currentTargetRivalRank = 0
			local lbl = ("%s ORB [P3]: %s (d=%d)"):format(stratTag, bestPow.label, math.floor(bestPowD))
			return bestPow.part, Vector3.new(bestPow.x, mpY, bestPow.z), true, false, lbl
		end
	end

	-- =========================================================
	-- CLIMBER / STANDARD GROWTH: HIGH-TIER PREY SNAKES + BIG CUBE CLUSTERS
	-- =========================================================
	local snakeSearchRadius = math.min(math.max(radius, 340), 460)
	local cands = {}
	local exactCount = 0
	local minSz = 1e9

	local function recordMinSz(sz)
		if sz < minSz then
			minSz = sz
		end
	end

	local function addFloorCubes(searchRad)
		for _, c in ipairs(v:GetChildren()) do
			if c.Name == "Cube" and c:IsA("BasePart") then
				local banUntil = unreachableTargets[c]
				if banUntil and now < banUntil then
					continue
				end

				local cp = c.Position
				if cp.Y > -500 and cp.Y <= mpY + 18 and c.Size.X <= maxEdibleCubeSize then
					local dx, dz = cp.X - mpX, cp.Z - mpZ
					local d = math.sqrt(dx * dx + dz * dz)
					if d < searchRad then
						local unsafe = safe
							and #threatHeads > 0
							and (
								pointInThreatZone(cp.X, cp.Z, myHalf, 10, threatSnakes, threatHeads)
								or isTargetCornerTrap(cp.X, cp.Z, arena, threatHeads)
							)
						if not unsafe then
							local ex = readExactCubeValue(c, false)
							if ex then
								exactCount = exactCount + 1
							end
							local sz = c.Size.X
							recordMinSz(sz)
							cands[#cands + 1] = {
								kind = "cube",
								part = c,
								root = nil,
								rivalRank = 0,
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
					local banUntil = unreachableTargets[headSeg.part] or unreachableTargets[sn.model]
					if not (banUntil and now < banUntil) then
						local dx, dz = headSeg.x - mpX, headSeg.z - mpZ
						local d = math.sqrt(dx * dx + dz * dz)
						local maxD = highTierPrey and snakeSearchRadius or math.min(radius, 115)
						if d < maxD then
							local aimX, aimZ = computeInterceptXZ(w, mpX, mpZ, myHalf, headSeg.x, headSeg.z, headSeg.vx, headSeg.vz, d)
							local unsafe = safe
								and #threatHeads > 0
								and (
									pointInThreatZone(headSeg.x, headSeg.z, myHalf, 8, threatSnakes, threatHeads)
									or pointInThreatZone(aimX, aimZ, myHalf, 8, threatSnakes, threatHeads)
									or isTargetCornerTrap(aimX, aimZ, arena, threatHeads)
								)
							if not unsafe then
								if allHaveExact and totalExact > 0 then
									exactCount = exactCount + 1
								end
								local ux = d > 0.01 and (dx / d) or 0
								local uz = d > 0.01 and (dz / d) or 0
								local recedingSpeed = (headSeg.vx * ux) + (headSeg.vz * uz)
								local adx, adz = aimX - mpX, aimZ - mpZ
								local ad = math.sqrt(adx * adx + adz * adz)
								cands[#cands + 1] = {
									kind = "snake_head",
									part = headSeg.part,
									root = sn.model,
									rivalRank = sn.rivalRank or 0,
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
									local unsafe = safe
										and #threatHeads > 0
										and (
											pointInThreatZone(seg.x, seg.z, myHalf, 12, threatSnakes, threatHeads)
											or isTargetCornerTrap(seg.x, seg.z, arena, threatHeads)
										)
									if not unsafe then
										local ux = d > 0.01 and (dx / d) or 0
										local uz = d > 0.01 and (dz / d) or 0
										cands[#cands + 1] = {
											kind = "snake_body",
											part = seg.part,
											root = sn.model,
											rivalRank = sn.rivalRank or 0,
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
					if not seg.isThreat and seg.sz < mySize * 0.985 and seg.sz >= mySize * 0.62 then
						local banUntil = unreachableTargets[seg.part]
						if not (banUntil and now < banUntil) then
							local dx, dz = seg.x - mpX, seg.z - mpZ
							local d = math.sqrt(dx * dx + dz * dz)
							if d < 200 then
								if not pointInThreatZone(seg.x, seg.z, myHalf, 36, threatSnakes, threatHeads)
									and not isTargetCornerTrap(seg.x, seg.z, arena, threatHeads)
								then
									recordMinSz(seg.sz)
									local ux = d > 0.01 and (dx / d) or 0
									local uz = d > 0.01 and (dz / d) or 0
									cands[#cands + 1] = {
										kind = "tail_snipe",
										part = seg.part,
										root = sn.model,
										rivalRank = 0,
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
		currentTargetRoot = nil
		currentTargetIsSnake = false
		currentTargetKind = "none"
		currentTargetRivalRank = 0
		return nil, nil, false, false, stratTag .. " Cruising open"
	end

	lastExactRatio = exactCount / math.max(1, #cands)
	local useExact = exactCount >= math.max(1, math.floor(#cands * 0.40))
	local alpha = 0.65 + sizePriority * 0.08
	local beta = 2.00 + sizePriority * 0.45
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

		local chasePen = 0
		if item.kind ~= "cube" then
			if item.d > 90 and item.recedingSpeed > 20 then
				chasePen = item.recedingSpeed * 2.6
			elseif item.recedingSpeed < -15 and item.d < 220 then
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
		currentTargetRoot = nil
		currentTargetIsSnake = false
		currentTargetKind = "none"
		currentTargetRivalRank = 0
		return nil, nil, false, false, ("%s Cruising (skipped %d wall/threat)"):format(stratTag, wallSkipped)
	end

	local isSnake = bestItem.kind ~= "cube"
	currentTarget = bestItem.part
	currentTargetRoot = bestItem.root
	currentTargetIsSnake = isSnake
	currentTargetKind = bestItem.kind
	currentTargetRivalRank = bestItem.rivalRank or 0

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
	local label = ("%s %s: %s (d=%d)"):format(stratTag, prefix, valLabel, math.floor(bestItem.d))
	local aimPos = Vector3.new(bestItem.aimX, mpY, bestItem.aimZ)

	return bestItem.part, aimPos, targetIsBig, isSnake, label
end

local targetCache = { t = 0 }
local function cachedTargetScan(me, myStableSz, radius, safe, threatSnakes, threatHeads, preySnakes, arena, isKingMode, myRank)
	local now = os.clock()
	local ttl = currentTargetIsSnake and 0.05 or 0.09
	if
		targetCache.me ~= me
		or targetCache.safe ~= safe
		or targetCache.radius ~= radius
		or targetCache.king ~= isKingMode
		or (targetCache.part and (
			not targetCache.part.Parent
			or (unreachableTargets[targetCache.part] and now < unreachableTargets[targetCache.part])
			or (currentTargetRoot and unreachableTargets[currentTargetRoot] and now < unreachableTargets[currentTargetRoot])
		))
		or now - targetCache.t > ttl
	then
		local part, aimPos, big, isSnake, lbl = scanTargets(me, myStableSz, radius, safe, threatSnakes, threatHeads, preySnakes, arena, isKingMode, myRank)
		targetCache = {
			t = now,
			me = me,
			safe = safe,
			radius = radius,
			king = isKingMode,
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
local function blacklistTargetAndRoot(target, root, expireClock)
	if target then
		unreachableTargets[target] = expireClock
		pickupTouchedAt[target] = nil
	end
	if root then
		unreachableTargets[root] = expireClock
		pickupTouchedAt[root] = nil
	end
	currentTarget = nil
	currentTargetRoot = nil
	currentTargetIsSnake = false
	currentTargetKind = "none"
	currentTargetRivalRank = 0
	lockPart = nil
	lockPickupRoot = nil
	lockTouchStartT = 0
	bypassSide = 0
	targetCache.t = 0
	pickupCache.t = 0
end

local function updateCircleAndTargetWatchdog(me, myStableSz, target, isSnake, threatSnakes, threatHeads)
	local now = os.clock()
	local mp = me.Position
	local myHalf = (myStableSz or me.Size.X) * 0.5

	if target and target.Parent then
		local dist = flat(target.Position - mp).Magnitude
		local isPickup = (currentTargetKind == "dice" or currentTargetKind == "gift" or currentTargetKind == "powerup")
		local isTopRival = (currentTargetRivalRank >= 2 and currentTargetRivalRank <= 4)

		if target ~= lockPart then
			lockPart = target
			lockIsSnake = isSnake
			lockIsPickup = isPickup
			lockIsTopRival = isTopRival
			lockPickupRoot = currentTargetRoot
			lockStartT = now
			lockBestDist = dist
			lockLastProgressT = now
			lockTouchStartT = 0
		else
			-- =========================================================
			-- ZERO-SPIN PICKUP COLLECTION LATCH (Fixes 4-5x spinning!)
			-- =========================================================
			if lockIsPickup then
				local pHalf = math.min(math.max(target.Size.X, target.Size.Z) * 0.5, 14)
				local touchDist = myHalf + pHalf + 7

				-- 1. If Dice rolling/growing UI just appeared after we got near a Dice -> INSTANT release!
				if currentTargetKind == "dice" and lockBestDist <= (touchDist + 24) and isDiceRollingUiActive() then
					blacklistTargetAndRoot(target, lockPickupRoot, now + 26)
					trailBuf = {}
					return true
				end

				-- 2. Latch first contact timestamp (NEVER resets when our wide snake overshoots!)
				local touchedT = pickupTouchedAt[target] or (lockPickupRoot and pickupTouchedAt[lockPickupRoot])
				if not touchedT then
					local directTouch = (dist <= touchDist)
					local grazedAndPassed = (lockBestDist <= touchDist + 10) and (dist > lockBestDist + 5)
					if directTouch or grazedAndPassed then
						touchedT = now
						pickupTouchedAt[target] = now
						if lockPickupRoot then
							pickupTouchedAt[lockPickupRoot] = now
						end
					end
				end

				-- 3. After just 0.18s post-touch (enough for server touch register), release IMMEDIATELY with ZERO circles!
				if touchedT and (now - touchedT) >= 0.18 then
					blacklistTargetAndRoot(target, lockPickupRoot, now + 22)
					trailBuf = {}
					return true
				end
			end

			local stallLimit = lockIsTopRival and 3.2 or (lockIsPickup and 2.4 or (lockIsSnake and 1.6 or 1.5))
			local totalLimit = lockIsTopRival and 11.0 or (lockIsPickup and 14.0 or (lockIsSnake and 4.2 or 3.6))
			if dist < lockBestDist - 3.5 then
				lockBestDist = dist
				lockLastProgressT = now
			elseif (now - lockLastProgressT > stallLimit) or (now - lockStartT > totalLimit) then
				local banDur = lockIsPickup and 12 or (lockIsSnake and 5 or 10)
				blacklistTargetAndRoot(target, lockPickupRoot, now + banDur)
				if activeRound then
					activeRound.stats.stalledDrops = activeRound.stats.stalledDrops + 1
				end
				return true
			end
		end
	else
		lockPart = nil
		lockPickupRoot = nil
		lockTouchStartT = 0
	end

	-- Tight orbit detector (1.5s window; immediately drops both target & parent model so we never spin!)
	if now - lastTrailT >= 0.15 then
		lastTrailT = now
		trailBuf[#trailBuf + 1] = { x = mp.X, z = mp.Z, t = now }
		while #trailBuf > 0 and (now - trailBuf[1].t) > 1.55 do
			table.remove(trailBuf, 1)
		end
		if #trailBuf >= 7 then
			local pathLen = 0
			for i = 2, #trailBuf do
				local dx = trailBuf[i].x - trailBuf[i - 1].x
				local dz = trailBuf[i].z - trailBuf[i - 1].z
				pathLen = pathLen + math.sqrt(dx * dx + dz * dz)
			end
			local first, last = trailBuf[1], trailBuf[#trailBuf]
			local netDisp = math.sqrt((last.x - first.x) ^ 2 + (last.z - first.z) ^ 2)
			if (pathLen > 24 and netDisp < 17) or (pathLen < 3.5) then
				blacklistTargetAndRoot(target, lockPickupRoot or currentTargetRoot, now + 12)
				trailBuf = {}
				if activeRound then
					activeRound.stats.antiCircleCount = activeRound.stats.antiCircleCount + 1
				end
				local arena = getArenaGeometry(genv.MERGE_WORLD, mp.X, mp.Z, myHalf + 1.8, me)
				local openPref = arena.openMag > 1 and Vector3.new(arena.openUX, 0, arena.openUZ) or nil
				antiCircleDir = pickBestSafeDir(me, myStableSz, openPref, threatSnakes, threatHeads)
				antiCircleUntil = now + 0.70
				return true
			end
		end
	end

	return false
end

local Window = SN:CreateWindow({
	Title = "Merge.io",
	Subtitle = "Custom Build v" .. CONFIG.SCRIPT_VERSION,
	Theme = Blue,
	Size = UDim2.fromOffset(500, 510),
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
local lastBoostRefreshT = 0
local pendingSave = false

-- Cleanly hold boost without spamming Ctl.press 120 times/sec (refreshes every 0.22s if held)
local function setBoostState(want, now)
	if want ~= boostHeldBySteer then
		boostHeldBySteer = want
		lastBoostRefreshT = now
		pcall(Ctl.press, "boost", want)
	elseif want and (now - lastBoostRefreshT) >= 0.22 then
		lastBoostRefreshT = now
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
		if autoLogRounds and activeRound and not pendingSave then
			pendingSave = true
			task.spawn(function()
				pcall(finalizeAndSaveRound, "killed", false)
				pendingSave = false
			end)
		end
		prevHeadPos = nil
		prevHeadT = 0
		lockPart = nil
		trailBuf = {}
		isFleeingState = false
		lastFleeDir = nil
		orbitSign = 0
		return
	end

	local now = os.clock()
	local mp = me.Position
	local myStableSz = getStableSizeX(me, now)
	local myHalf = myStableSz * 0.5 + 1.8

	if autoLogRounds then
		if not activeRound then
			beginNewRound(me)
		elseif activeRound.snakeModel ~= me.Parent then
			local prevRound = activeRound
			activeRound = nil
			beginNewRound(me)
			task.spawn(function()
				local savedCur = activeRound
				activeRound = prevRound
				pcall(finalizeAndSaveRound, "respawned", true)
				activeRound = savedCur
			end)
		end
	end

	-- FIX #1B: Unfrozen live own-speed & heading tracker (samples cleanly every >= 0.045s!)
	if not prevHeadPos then
		prevHeadPos = mp
		prevHeadT = now
	else
		local dt = now - prevHeadT
		if dt >= 0.045 then
			local delta = flat(mp - prevHeadPos)
			local mag = delta.Magnitude
			if mag > 0.25 then
				currentHeading = delta.Unit
			end
			if dt < 0.55 and mag > 0.05 then
				local spd = math.clamp(mag / dt, 15, 260)
				mySpeed = mySpeed * 0.55 + spd * 0.45
			end
			prevHeadPos = mp
			prevHeadT = now
		end
	end

	-- 1. REAL-TIME snake, arena geometry, and #1 Leaderboard strategy evaluation EVERY Heartbeat
	local threatSnakes, threatHeads, preySnakes, inDanger, closestGap, threatCount = analyzeSnakes(me, myStableSz)
	local arena = getArenaGeometry(genv.MERGE_WORLD, mp.X, mp.Z, myHalf, me)
	local isKingMode, myRank = updateLeaderboardStrategy(me, myStableSz, threatHeads, preySnakes)

	local dir = nil
	local wantBoost = autoBoostOn or speedOn
	local brakingForTurn = false
	local activeMode = "CRUISE"
	local activeTarget = nil
	local activeTargetDist = nil

	if (godOn or godFarm) and inDanger then
		antiCircleUntil = 0
		local evadeTag
		dir, evadeTag = pickBestEscapeDirRollout(me, myStableSz, threatSnakes, threatHeads, arena)
		if godFarm then
			genv.MERGE_INF = true
			wantBoost = true
		end
		activeMode = evadeTag
		targetDebugText = ("%s (%d threat%s, gap=%d)"):format(
			activeMode,
			math.max(1, threatCount),
			threatCount == 1 and "" or "s",
			math.floor(closestGap)
		)
	elseif now < antiCircleUntil and antiCircleDir then
		dir = pickBestSafeDir(me, myStableSz, antiCircleDir, threatSnakes, threatHeads)
		if godFarm and alwaysBoostSmart then
			wantBoost = true
		end
		activeMode = "ANTI-CIRCLE"
		targetDebugText = "Breaking circle (open area)"
	else
		if playOn or godFarm then
			local target, aimPos, targetIsBig, isSnake, lbl =
				cachedTargetScan(me, myStableSz, scanRadius, godFarm, threatSnakes, threatHeads, preySnakes, arena, isKingMode, myRank)
			activeTarget = target
			if updateCircleAndTargetWatchdog(me, myStableSz, target, isSnake, threatSnakes, threatHeads) then
				-- Immediately re-scan for next target on this very frame (zero wasted pause after eating an item!)
				local nextTarget, nextAim, _, nextIsSnake, nextLbl =
					cachedTargetScan(me, myStableSz, scanRadius, godFarm, threatSnakes, threatHeads, preySnakes, arena, isKingMode, myRank)
				if nextTarget and nextTarget.Parent then
					activeTarget = nextTarget
					local np = nextAim or nextTarget.Position
					activeTargetDist = flat(nextTarget.Position - mp).Magnitude
					dir = steerFastestToPoint(me, myStableSz, nextTarget, np, threatSnakes, threatHeads)
						or pickBestSafeDir(me, myStableSz, dirTo(mp, np), threatSnakes, threatHeads)
					lbl = nextLbl
					activeMode = nextIsSnake and "HUNT" or (currentTargetKind == "dice" and "DICE" or (currentTargetKind == "gift" and "GIFT" or "CUBE"))
				else
					dir = antiCircleDir or pickBestSafeDir(me, myStableSz, currentHeading, threatSnakes, threatHeads)
					lbl = "Switching target"
					activeMode = "ANTI-CIRCLE"
				end
				if godFarm and alwaysBoostSmart then
					wantBoost = true
				end
			elseif target and target.Parent then
				local tp = target.Position
				local liveDist = flat(tp - mp).Magnitude
				activeTargetDist = liveDist
				local steerPoint = aimPos or tp

				if isSnake then
					local vel = segVelCache[target]
					if vel and (vel.samples or 0) >= 2 then
						local ix, iz = computeInterceptXZ(genv.MERGE_WORLD, mp.X, mp.Z, myStableSz * 0.5 + 1.4, tp.X, tp.Z, vel.vx, vel.vz, liveDist)
						steerPoint = Vector3.new(ix, mp.Y, iz)
					else
						steerPoint = tp
					end
				end

				local isPickup = (currentTargetKind == "dice" or currentTargetKind == "gift" or currentTargetKind == "powerup")
				local isPriorityPath = isPickup or (currentTargetRivalRank >= 2 and currentTargetRivalRank <= 6)
				local alreadyTouchedPickup = isPickup and (pickupTouchedAt[target] ~= nil or (currentTargetRoot and pickupTouchedAt[currentTargetRoot] ~= nil))

				if alreadyTouchedPickup and currentHeading then
					-- Drive cleanly straight through after contact for the brief 0.18s confirm (ZERO 180-deg whip-back!)
					dir = currentHeading
				elseif isPriorityPath then
					-- Shortest-tangent direct bypass around internal walls for Dice, Small Gifts, PowerOrbs, and #2/#3/#4 rivals!
					dir = steerFastestToPoint(me, myStableSz, target, steerPoint, threatSnakes, threatHeads)
						or pickBestSafeDir(me, myStableSz, dirTo(mp, steerPoint), threatSnakes, threatHeads)
				else
					local rawDir = dirTo(mp, steerPoint)
					if rawDir then
						local w = genv.MERGE_WORLD
						if isPointBlocked(w, mp.X + rawDir.X * 16, mp.Z + rawDir.Z * 16, myHalf)
							or isPointBlocked(w, mp.X + rawDir.X * 32, mp.Z + rawDir.Z * 32, myHalf)
						then
							dir = pickBestSafeDir(me, myStableSz, rawDir, threatSnakes, threatHeads)
						else
							dir = rawDir
						end
					end
				end

				if currentTargetKind == "dice" then
					activeMode = "DICE"
				elseif currentTargetKind == "gift" then
					activeMode = "GIFT"
				elseif currentTargetKind == "powerup" then
					activeMode = "POWERUP"
				else
					activeMode = isSnake and "HUNT" or "CUBE"
				end

				if godFarm then
					local baseBoost = wantBoost or alwaysBoostSmart or targetIsBig or isSnake or isPickup
					if baseBoost and smartTurnBrake and not alreadyTouchedPickup and not autoBoostOn and not speedOn and dir and currentHeading then
						local alignDot = currentHeading.X * dir.X + currentHeading.Z * dir.Z
						local brakeRange = isPickup and (34 + myStableSz * 1.1) or (70 + myStableSz * 2.5)
						local closeRange = isPickup and (20 + myStableSz * 0.7) or (26 + myStableSz * 1.5)
						if (liveDist < brakeRange and alignDot < 0.80) or (liveDist < closeRange and alignDot < 0.88) then
							baseBoost = false
							brakingForTurn = true
							activeMode = "TURN"
						end
					end
					wantBoost = baseBoost
				end
			else
				local openPref = (arena.wallPressure > 0.25 and arena.openMag > 1)
					and Vector3.new(arena.openUX, 0, arena.openUZ)
					or currentHeading
				dir = pickBestSafeDir(me, myStableSz, openPref, threatSnakes, threatHeads)
				if godFarm and alwaysBoostSmart then
					wantBoost = true
				end
				activeMode = "CRUISE"
			end
			targetDebugText = brakingForTurn and (lbl .. " [TURN]") or lbl
		elseif auraOn then
			local t2, aim2, _, _, lbl2 = cachedTargetScan(me, myStableSz, auraR, false, threatSnakes, threatHeads, preySnakes, arena, false, myRank)
			activeTarget = t2
			if t2 and t2.Parent then
				activeTargetDist = flat(t2.Position - mp).Magnitude
				dir = pickBestSafeDir(me, myStableSz, dirTo(mp, aim2 or t2.Position), threatSnakes, threatHeads)
				activeMode = "CUBE"
			end
			targetDebugText = lbl2
		end
	end

	if playOn or godOn or auraOn or godFarm then
		if dir then
			steerLock = true
			Ctl.force(dir)
		elseif steerLock then
			steerLock = false
			Ctl.force(nil)
		end

		if godFarm or autoBoostOn or speedOn then
			setBoostState(wantBoost, now)
		end
	elseif steerLock then
		steerLock = false
		Ctl.force(nil)
	end

	if autoLogRounds and activeRound then
		recordRoundTick(me, myStableSz, activeMode, wantBoost, dir, activeTarget, activeTargetDist, arena, threatHeads, threatSnakes)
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
		if playOn or godOn or auraOn or godFarm or autoLogRounds then
			pcall(stepSteer)
		elseif steerLock then
			steerLock = false
			Ctl.force(nil)
		end
	end)
end
ensureSteer()
installPickupWatcher()

local Main = Window:CreateTab({ Name = "Main", Icon = "rocket" })
local m1 = Main:CreateSection("Speed")

local function holdBoost(on, active)
	while alive and on and active() do
		pcall(Ctl.press, "boost", true)
		task.wait(0.25)
	end
	if not autoBoostOn and not speedOn and not godFarm then
		setBoostState(false, os.clock())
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
				setBoostState(false, os.clock())
			end
		end
	end,
})
m3:CreateToggle({
	Name = "Priority #1: Free White Dice (DiceNormal, fastest path)",
	Default = true,
	Callback = function(on)
		targetDice = on
		pickupCache.t = 0
		targetCache.t = 0
	end,
})
m3:CreateToggle({
	Name = "Priority #2: Small Gifts (rarest -> least rarest)",
	Default = true,
	Callback = function(on)
		targetGifts = on
		pickupCache.t = 0
		targetCache.t = 0
	end,
})
m3:CreateToggle({
	Name = "Priority #3: PowerOrbs (shield/boost/magnet)",
	Default = true,
	Callback = function(on)
		targetPowerups = on
		pickupCache.t = 0
		targetCache.t = 0
	end,
})
m3:CreateToggle({
	Name = "Smart #1 Strategy (KING: hunt #2/#3/#4 | CLIMB: evade+grow)",
	Default = true,
	Callback = function(on)
		smartLeaderboardStrategy = on
		targetCache.t = 0
	end,
})
m3:CreateSlider({
	Name = "PowerOrb scan radius (Dice & Gifts scan full map)",
	Min = 150,
	Max = 1200,
	Default = 450,
	Step = 50,
	Callback = function(n)
		powerupRadius = n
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
m3:CreateToggle({
	Name = "Anti-corner arena ring + pincer evasion",
	Default = true,
	Callback = function(on)
		antiCornerRing = on
	end,
})
m3:CreateToggle({
	Name = "Avoid corner-trap targets near giants",
	Default = true,
	Callback = function(on)
		avoidCornerTraps = on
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
				local now = os.clock()
				local myStSz = getStableSizeX(me, now)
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
								h.FillColor = getStableSizeX(p, now) >= myStSz * 0.995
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

local pickupHl = {}
v1:CreateToggle({
	Name = "Dice/Gift/Orb ESP (gold=Dice, pink/red=Gift, cyan=Orb)",
	Callback = function(on, active)
		if not on then
			for _, h in pairs(pickupHl) do
				pcall(function() h:Destroy() end)
			end
			pickupHl = {}
			return
		end
		while alive and active() do
			local me = myCube()
			if me then
				local dList, gList, pList = scanWorldPickups(me)
				local seen = {}
				local function tagList(list, fillCol, transp)
					for _, pk in ipairs(list) do
						local targetObj = pk.root or pk.part
						if targetObj and targetObj.Parent then
							seen[targetObj] = true
							local h = pickupHl[targetObj]
							if not h then
								h = Instance.new("Highlight")
								h.FillTransparency = transp
								h.OutlineColor = Color3.fromRGB(255, 255, 255)
								h.Parent = targetObj
								pickupHl[targetObj] = h
							end
							h.FillColor = fillCol
						end
					end
				end
				tagList(dList, Color3.fromRGB(255, 215, 40), 0.22)
				tagList(gList, Color3.fromRGB(255, 70, 170), 0.25)
				tagList(pList, Color3.fromRGB(40, 220, 255), 0.38)
				for obj, h in pairs(pickupHl) do
					if not seen[obj] then
						pcall(function() h:Destroy() end)
						pickupHl[obj] = nil
					end
				end
			end
			task.wait(0.35)
		end
		for _, h in pairs(pickupHl) do
			pcall(function() h:Destroy() end)
		end
		pickupHl = {}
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

local logSec = Set:CreateSection("Round Telemetry (JSON)")
local lblLog = logSec:CreateLabel(logStatusText)
task.spawn(function()
	while alive and task.wait(0.75) do
		pcall(function()
			lblLog:SetText(logStatusText)
		end)
	end
end)

logSec:CreateToggle({
	Name = "Auto-log every round to JSON (" .. CONFIG.LOG_FILE .. ")",
	Default = true,
	Callback = function(on)
		autoLogRounds = on
	end,
})

logSec:CreateButton({
	Name = "Save live round snapshot now",
	Callback = function()
		if not activeRound then
			N("Telemetry", "No active round running")
			return
		end
		local saved = finalizeAndSaveRound("manual_snapshot", true)
		local me = myCube()
		if me then
			beginNewRound(me)
		end
		if saved then
			N("Telemetry", "Saved snapshot #" .. saved.roundId)
		end
	end,
})

logSec:CreateButton({
	Name = "Copy latest round JSON",
	Callback = function()
		local store = loadStoredLogStore()
		if #store.rounds == 0 then
			N("Telemetry", "No rounds logged yet")
			return
		end
		local latest = store.rounds[#store.rounds]
		local okEnc, jsonStr = pcall(function()
			return HttpService:JSONEncode(latest)
		end)
		local copyFn = setclipboard or toclipboard
		if okEnc and copyFn then
			pcall(copyFn, jsonStr)
			N("Telemetry", ("Copied round #%d (%d chars)"):format(latest.roundId or #store.rounds, #jsonStr))
		else
			N("Telemetry", "Clipboard unavailable — grab " .. CONFIG.LOG_FILE)
		end
	end,
})

logSec:CreateButton({
	Name = "Copy ALL rounds JSON",
	Callback = function()
		local store = loadStoredLogStore()
		if #store.rounds == 0 then
			N("Telemetry", "No rounds logged yet")
			return
		end
		local okEnc, jsonStr = pcall(function()
			return HttpService:JSONEncode(store)
		end)
		local copyFn = setclipboard or toclipboard
		if okEnc and copyFn then
			pcall(copyFn, jsonStr)
			N("Telemetry", ("Copied %d rounds (%d chars)"):format(#store.rounds, #jsonStr))
		else
			N("Telemetry", "Clipboard unavailable — grab " .. CONFIG.LOG_FILE)
		end
	end,
})

logSec:CreateButton({
	Name = "Copy Detected Pickups & Workspace Tree",
	Callback = function()
		local dump = buildWorkspacePickupDebugDump(myCube())
		local okEnc, jsonStr = pcall(function()
			return HttpService:JSONEncode(dump)
		end)
		local copyFn = setclipboard or toclipboard
		if okEnc and copyFn then
			pcall(copyFn, jsonStr)
			N(
				"Pickup Scan",
				("Copied: %d dice, %d gifts, %d orbs (%d chars)"):format(
					#dump.detectedDiceNow,
					#dump.detectedGiftsNow,
					#dump.detectedPowerupsNow,
					#jsonStr
				)
			)
		else
			N("Pickup Scan", ("Found %d dice, %d gifts, %d orbs"):format(#dump.detectedDiceNow, #dump.detectedGiftsNow, #dump.detectedPowerupsNow))
		end
	end,
})

logSec:CreateButton({
	Name = "Clear rounds.json log",
	Callback = function()
		local emptyStore = {
			schemaVersion = "1.1",
			scriptVersion = CONFIG.SCRIPT_VERSION,
			rounds = {},
		}
		persistLogStore(emptyStore)
		N("Telemetry", "Cleared " .. CONFIG.LOG_FILE)
	end,
})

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

-- Cleanly tear down connections & flush any active round when reloading from GitHub
genv.MERGE_CLEANUP = function()
	if autoLogRounds and activeRound then
		pcall(finalizeAndSaveRound, "script_reloaded", true)
	end
	alive = false
	playOn, godOn, auraOn, godFarm = false, false, false, false
	autoBoostOn, speedOn = false, false
	currentTarget, currentTargetRoot, currentTargetIsSnake, currentTargetKind, currentTargetRivalRank = nil, nil, false, "none", 0
	currentHeading, prevHeadPos, bypassSide, bypassTargetPart = nil, nil, 0, nil
	isFleeingState, lastFleeDir, orbitSign, jukeSide, jukeUntil, fleeLockUntil = false, nil, 0, 0, 0, 0
	lockPart, antiCircleDir, antiCircleUntil = nil, nil, 0
	trailBuf = {}
	arenaCache.data = nil
	genv.MERGE_INF = false
	if steerConn then
		steerConn:Disconnect()
		steerConn = nil
	end
	if pickupAddedConn then
		pickupAddedConn:Disconnect()
		pickupAddedConn = nil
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
	for _, h in pairs(pickupHl) do
		pcall(function()
			h:Destroy()
		end)
	end
	pickupHl = {}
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

SN:Notify({ Title = "Merge.io", Content = "Custom build v" .. CONFIG.SCRIPT_VERSION .. " loaded", Duration = 3 })
