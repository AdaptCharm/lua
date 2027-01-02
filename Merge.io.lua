-- Merge.io — Standalone Merged Script (v27.0 — Head-Only Bailout Fix + Starter-Snake Guard + Verified Pure-ASCII ZIP/Bundle Archiver)
-- Replaces Skyline Network Loader + Loader Core + Merge.io.lua
-- Load via: loadstring(game:HttpGet("https://raw.githubusercontent.com/AdaptCharm/lua/main/Merge.io.lua?t=" .. os.time()))()

local CONFIG = {
	GAME_ID = 10780713236, -- Merge.io Universe/GameId
	ENFORCE_GAME_ID = true,
	UI_LIB_URL = "https://gitlab.com/skyline-network-team/skyline-network/-/raw/main/Skyline%20Network/Skyline%20Network%20UI.luau?ref_type=heads",
	SCRIPT_VERSION = "27.0",
	LOG_FOLDER = "MergeIO_Logs",
	LOG_FILE = "MergeIO_Logs/rounds.json",
	LIVE_LOG_FILE = "MergeIO_Logs/live_round.json",
	VISITED_SERVERS_FILE = "MergeIO_Logs/visited_servers.json",
	HANDOFF_FILE = "MergeIO_Logs/handoff.json",
	ZIP_FILE = "MergeIO_Logs/MergeIO_Logs.zip",
	ZIP_ROOT_MIRROR = "MergeIO_Logs.zip",
	BUNDLE_FILE = "MergeIO_Logs/all_logs_bundle.json",
	ZIP_LIVE_INTERVAL_SEC = 12.0,
	GITHUB_RAW_URL = "https://raw.githubusercontent.com/AdaptCharm/lua/main/Merge.io.lua",
	LIVE_FLUSH_SEC = 0.75,
	MAX_STORED_ROUNDS = 40,
	REPLAY_BUFFER_LEN = 60, -- 60 samples @ 0.25s = last 15 seconds before death
	MAX_ROUND_EVENTS = 120, -- Full-round anomaly, pickup outcome, near-miss & Lua error log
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

-- Shared module namespaces (keeps top-level locals well below Luau's 200-local compile limit)
local OPT, ST, C, F = {}, { alive = true }, {}, {}

local Players = game:GetService("Players")
local RS = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local VirtualUser = game:GetService("VirtualUser")
local UIS = game:GetService("UserInputService")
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

function F.N(t, c)
	SN:Notify({ Title = t, Content = tostring(c or ""), Duration = 3 })
end

function F.wait(active, s)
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

function F.myCube()
	local s = Cam.CameraSubject
	if s and s:IsA("MeshPart") and s.Parent and s.Parent.Name == "Snake" then
		return s
	end
end

function F.view()
	for _, f in ipairs(workspace:GetChildren()) do
		if f.Name == "CubeView" and #f:GetChildren() > 0 then
			return f
		end
	end
end

function F.flat(v)
	return Vector3.new(v.X, 0, v.Z)
end

function F.dirTo(from, to)
	local d = F.flat(to - from)
	if d.Magnitude < 0.01 then
		return nil
	end
	return d.Unit
end

function F.wrapAngle(a)
	return ((a + math.pi) % (math.pi * 2)) - math.pi
end

function F.round1(n)
	if type(n) ~= "number" or n ~= n or n == math.huge or n == -math.huge then
		return 0
	end
	return math.floor(n * 10 + 0.5) / 10
end

function F.round2(n)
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
	td = 1e42,
	qd = 1e45,
	qad = 1e45,
	qtd = 1e45,
	qid = 1e48,
	qnd = 1e48,
	qud = 1e48,
	sxd = 1e51,
	sd = 1e51,
	spd = 1e54,
	sed = 1e54,
	ocd = 1e57,
	od = 1e57,
	nod = 1e60,
	nd = 1e60,
	vg = 1e63,
	v = 1e63,
	uvg = 1e66,
	dvg = 1e69,
	tvg = 1e72,
	qavg = 1e75,
	qvg = 1e75,
	qivg = 1e78,
	sxvg = 1e81,
	spvg = 1e84,
	ocvg = 1e87,
	novg = 1e90,
	tg = 1e93,
}
C.valCache = setmetatable({}, { __mode = "k" })

function F.parseValueText(str)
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

function F.formatShort(n)
	if not n or n ~= n then
		return "?"
	end
	if n >= 1e93 then
		return ("%.1fTg"):format(n / 1e93)
	elseif n >= 1e90 then
		return ("%.1fNovg"):format(n / 1e90)
	elseif n >= 1e87 then
		return ("%.1fOcvg"):format(n / 1e87)
	elseif n >= 1e84 then
		return ("%.1fSpvg"):format(n / 1e84)
	elseif n >= 1e81 then
		return ("%.1fSxvg"):format(n / 1e81)
	elseif n >= 1e78 then
		return ("%.1fQivg"):format(n / 1e78)
	elseif n >= 1e75 then
		return ("%.1fQavg"):format(n / 1e75)
	elseif n >= 1e72 then
		return ("%.1fTvg"):format(n / 1e72)
	elseif n >= 1e69 then
		return ("%.1fDvg"):format(n / 1e69)
	elseif n >= 1e66 then
		return ("%.1fUvg"):format(n / 1e66)
	elseif n >= 1e63 then
		return ("%.1fVg"):format(n / 1e63)
	elseif n >= 1e60 then
		return ("%.1fNod"):format(n / 1e60)
	elseif n >= 1e57 then
		return ("%.1fOcd"):format(n / 1e57)
	elseif n >= 1e54 then
		return ("%.1fSpd"):format(n / 1e54)
	elseif n >= 1e51 then
		return ("%.1fSxd"):format(n / 1e51)
	elseif n >= 1e48 then
		return ("%.1fQid"):format(n / 1e48)
	elseif n >= 1e45 then
		return ("%.1fQad"):format(n / 1e45)
	elseif n >= 1e42 then
		return ("%.1fTd"):format(n / 1e42)
	elseif n >= 1e39 then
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

-- Merge.io exact physical size-to-value law: Size.X(2^k) = min(28.80, 3.32 + 0.28 * k)
-- Verified to 2 decimal places: 3.60=2, 6.12=1K, 10.88=134.2M, 11.16=268.4M, 11.72=1.1B, 12.00=2.1B, 28.80=2.5Oc (cap!)
function F.sizeToValue(sz)
	if type(sz) ~= "number" or sz < 3.45 or sz >= 28.2 then
		return nil
	end
	local k = math.floor((sz - 3.32) / 0.28 + 0.5)
	if k < 1 then
		k = 1
	elseif k > 90 then
		k = 90
	end
	return 2 ^ k
end

-- Rejects stale pooled SurfaceGui/BillboardGui labels (e.g. a recycled MeshPart claiming 19.8Oc or 40.6No on a 1.1B or 128 cube!)
function F.isValueConsistentWithSize(val, sz)
	if type(val) ~= "number" or val <= 0 or val ~= val then
		return false
	end
	if type(sz) ~= "number" or sz < 3.45 then
		-- Newly spawning cubes (sz < 3.45) cannot legitimately be Oc/No/Dc/Ud giants
		return val < 1e24
	end
	if sz >= 28.2 then
		-- Physically capped mega-cubes (>= 28.2 studs) must be at least 1Sp (2^80+); below that is stale low-tier text
		return val >= 1e24
	end
	local phys = F.sizeToValue(sz)
	if not phys then
		return true
	end
	-- Allow generous +/- 5 tiers (32x) for transient merge-pop animation, while blocking 10^15x pooled giant ghosts!
	return (val >= phys / 32) and (val <= phys * 32)
end

-- Verifies a TextLabel AND its ancestor SurfaceGui/BillboardGui are genuinely enabled & visible (ignores disabled pooled GUIs!)
function F.isLabelActiveOnPart(desc)
	if not desc or not desc.Parent or not desc.Visible then
		return false
	end
	local cur = desc.Parent
	local depth = 0
	while cur and depth < 8 do
		depth = depth + 1
		if cur:IsA("SurfaceGui") or cur:IsA("BillboardGui") then
			return cur.Enabled ~= false
		elseif cur:IsA("GuiObject") then
			if not cur.Visible then
				return false
			end
		elseif cur:IsA("BasePart") or cur:IsA("Model") then
			return true
		end
		cur = cur.Parent
	end
	return true
end

function F.findNumericLabel(container)
	if not container then
		return nil, nil, nil
	end
	for _, desc in ipairs(container:GetDescendants()) do
		if desc:IsA("TextLabel") and F.isLabelActiveOnPart(desc) then
			local txt = desc.Text
			if txt and txt ~= "" then
				local parsed = F.parseValueText(txt)
				if parsed then
					return desc, txt, parsed
				end
			end
		end
	end
	return nil, nil, nil
end

function F.readValueFromAttributes(inst)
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
				local p = F.parseValueText(v)
				if p then
					return p
				end
			end
		end
	end
	return nil
end

function F.readExactCubeValue(part, checkModelFallback)
	local now = os.clock()
	local rawSx = part.Size.X
	local stableSx = F.getStableSizeX(part, now)
	local refSx = (stableSx >= 3.45) and stableSx or rawSx

	local cached = C.valCache[part]
	if cached then
		if cached.lbl and F.isLabelActiveOnPart(cached.lbl) then
			local txt = cached.lbl.Text
			if txt ~= cached.lastTxt then
				cached.lastTxt = txt
				local pv = F.parseValueText(txt)
				cached.val = (pv and F.isValueConsistentWithSize(pv, refSx)) and pv or nil
				cached.checkedAt = now
			end
			if cached.val and F.isValueConsistentWithSize(cached.val, refSx) then
				return cached.val
			end
		else
			local ttl = (checkModelFallback or refSx >= 24) and 0.45 or 1.8
			if math.abs(cached.sx - refSx) < 0.05 and (now - (cached.checkedAt or 0)) < ttl then
				if not cached.val or F.isValueConsistentWithSize(cached.val, refSx) then
					return cached.val
				end
			end
		end
	end

	local lbl, lastTxt, val = F.findNumericLabel(part)
	if val and not F.isValueConsistentWithSize(val, refSx) then
		lbl, lastTxt, val = nil, nil, nil
	end

	-- Model fallback ONLY inspects enabled BillboardGuis (floating head nametag/score) — NEVER tail SurfaceGuis!
	if not val and checkModelFallback and part.Parent and part.Parent.Name == "Snake" then
		for _, ch in ipairs(part.Parent:GetDescendants()) do
			if ch:IsA("BillboardGui") and ch.Enabled ~= false then
				local bLbl, bTxt, bVal = F.findNumericLabel(ch)
				if bVal and F.isValueConsistentWithSize(bVal, refSx) then
					lbl, lastTxt, val = bLbl, bTxt, bVal
					break
				end
			end
		end
	end

	if not val then
		local av = F.readValueFromAttributes(part)
		if av and F.isValueConsistentWithSize(av, refSx) then
			val = av
		end
	end

	if not val then
		for _, ch in ipairs(part:GetChildren()) do
			if ch:IsA("NumberValue") or ch:IsA("IntValue") then
				local v = ch.Value
				local ln = ch.Name:lower()
				if v and v > 0 then
					local cand = ((ln:find("tier") or ln:find("exp") or ln:find("pow")) and v <= 90) and (2 ^ v) or v
					if F.isValueConsistentWithSize(cand, refSx) then
						val = cand
						break
					end
				end
			elseif ch:IsA("StringValue") then
				local p = F.parseValueText(ch.Value)
				if p and F.isValueConsistentWithSize(p, refSx) then
					val = p
					break
				end
			end
		end
	end

	-- Exact physical fallback for all non-capped cubes (Size.X < 28.2) using Merge.io's exact 3.32 + 0.28*k formula!
	if not val and refSx >= 3.45 and refSx < 28.2 then
		val = F.sizeToValue(refSx)
	end

	C.valCache[part] = { sx = refSx, val = val, lbl = lbl, lastTxt = lastTxt, checkedAt = now }
	return val
end

-- Always returns our true validated numeric value (authoritative HUD "Top Cubes!" -> validated cube label -> exact physical size!)
function F.getMyExactValue(me)
	local now = os.clock()
	local myStableSz = me and F.getStableSizeX(me, now) or 0
	-- While spawning (sz < 3.45), ignore stale leaderboard/cached mega-values from a previous run!
	if myStableSz < 3.45 then
		return nil
	end
	local hudVal = C.hudLeaderboardCache and C.hudLeaderboardCache.myValue or nil
	if hudVal and (myStableSz >= 28.2 or F.isValueConsistentWithSize(hudVal, myStableSz)) then
		ST.lastKnownMyExact = hudVal
		return hudVal
	end
	local v = me and F.readExactCubeValue(me, true) or nil
	if v and (myStableSz >= 28.2 or F.isValueConsistentWithSize(v, myStableSz)) then
		ST.lastKnownMyExact = v
		return v
	end
	if myStableSz < 28.2 then
		local pv = F.sizeToValue(myStableSz)
		ST.lastKnownMyExact = pv
		return pv
	end
	return ST.lastKnownMyExact
end

C.snakeNameCache = setmetatable({}, { __mode = "k" })
function F.readSnakeOwnerName(snakeModel)
	if not snakeModel then
		return nil
	end
	local now = os.clock()
	local cached = C.snakeNameCache[snakeModel]
	if cached and (now - cached.t) < 2.0 then
		return cached.name
	end
	local found = nil
	pcall(function()
		for _, d in ipairs(snakeModel:GetDescendants()) do
			if d:IsA("TextLabel") and d.Visible then
				local txt = d.Text
				if type(txt) == "string" and txt ~= "" then
					local clean = txt:gsub("<[^>]+>", ""):match("^%s*(.-)%s*$")
					if clean and #clean >= 2 and #clean <= 28 and not F.parseValueText(clean) and not clean:match("^%d+$") then
						found = clean
						break
					end
				end
			end
		end
	end)
	C.snakeNameCache[snakeModel] = { t = now, name = found }
	return found
end

-- =========================================================
-- MERGE-POP IMMUNE STABLE SIZE TRACKING
-- Merge.io pulses part.Size upward (+20-35%) for ~0.3s during merge animations.
-- Tracking a 0.70s rolling minimum prevents transient spikes from making predators look like prey!
-- =========================================================
C.stableSizeCache = setmetatable({}, { __mode = "k" }) -- [part] = { hist = { {t, s}, ... }, lastSampleT = 0 }
C.threatLatchCache = setmetatable({}, { __mode = "k" }) -- [snakeModel] = { untilT, threatSize, threatExact }

function F.getStableSizeX(part, now)
	local raw = part.Size.X
	local rec = C.stableSizeCache[part]
	if not rec then
		rec = { hist = { { t = now, s = raw } }, lastSampleT = now }
		C.stableSizeCache[part] = rec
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
function F.pointToSegDistXZ(ax, az, bx, bz, px, pz)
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
OPT.playOn, OPT.godOn, OPT.auraOn, OPT.auraR, OPT.godFarm = false, false, false, 60, true
OPT.autoBoostOn, OPT.speedOn = false, false
genv.MERGE_INF = true -- Smart auto play is ON by default for Overnight AFK

OPT.targetDice = true -- PRIORITY #1: Immediately target free white Dice (DiceNormal) across the entire map
OPT.targetGifts = true -- PRIORITY #2: Target small free gifts sorted rarest -> least rarest (red/epic > blue/rare > common)
OPT.targetPowerups = false -- PRIORITY #3: PowerOrbs OFF by default (Orb/Ring logged 0/18 collected; toggle ON if needed)
OPT.smartLeaderboardStrategy = true -- Auto-switch: KING #1 (hunt #2/#3/#4 rivals) <-> CLIMBER #2+ (evade + rapid growth)
OPT.smartSkipWeakCubes = true -- Automatically skip worthless low-tier floor cubes once huge / #1 (patrol center for Dice & Rare Gifts!)
OPT.liveTelemetry = true -- Stream real-time current-round telemetry to MergeIO_Logs/live_round.json with [USER]/[BOT] prefixes
OPT.autoZipLogs = true -- Automatically compress telemetry JSON files into MergeIO_Logs.zip whenever updated
OPT.killBeforeDice = true -- Smart Kill-Before-Dice: finish a close high-value kill first, THEN multiply with Dice!
OPT.autoPlaytimeGifts = true -- Auto-claim Playtime Gifts (including 1h Big Prize) by default
OPT.autoClaimQuests = true -- Auto-claim completed Quests (Daily / Weekly / Achievements + Completion Rewards) by default
OPT.autoSpinWheel = true -- Auto-spin FREE Wheel spins by default (never clicks Robux spins!)
OPT.autoSpendPoints = true -- Auto-spend free level-up Stat Points by default
OPT.autoGemUpgrades = true -- Auto-upgrade abilities with free Gems/Diamonds (strictly Robux-safe)
OPT.autoPickPerks = true -- Auto-open red Perk Card button & pick best growth/speed card (Turbo, Double Dash, Magnet, etc.)
OPT.autoUseActivePerk = true -- Auto-trigger active perk (Dash / Double Dash) for lunge-kills, Dice sprints & escapes!
OPT.autoEnterPortal = true -- Overnight AFK: automatically dismiss popups & walk through the Play portal after joining/hopping!
OPT.autoMinimizeMenu = true -- Overnight AFK: auto-minimize the script menu after server hop or entering the Play portal
OPT.antiAfk = true -- Overnight AFK: prevent Roblox 20-minute idle disconnect by default!
OPT.emergencyBailout = true -- PRE-COMBAT ESCAPE: Hop servers BEFORE killer bites tail/triggers combat tag!
OPT.bailoutHopGap = 64 -- Trigger pre-cached Server Hop when doomed (0 safe rays >= 0.20s) within this REAL head gap (studs)
OPT.bailoutTailGap = 54 -- Pre-combat tail guard: Server Hop BEFORE a closing killer bites ANY of our tail cubes!
OPT.bailoutKickGap = 24 -- Last-split-second hard disconnect (LP:Kick) ONLY inside this REAL gap (never from 100+ studs!)
OPT.bailoutAllowKick = true -- Allow LP:Kick fail-safe if teleport hasn't finished (turn OFF for 100% AFK Server-Hop-only)
OPT.bailoutSkipTiny = true -- Never emergency-hop/kick tiny starter snakes (< 1M / sz 9.0)
OPT.bailoutDryRun = false -- Test/Verify mode: notifies & logs when bailout WOULD trigger without actually hopping/kicking
OPT.bailoutAutoReload = true -- Auto-queue script via queue_on_teleport when hopping servers
OPT.hopAwayFromGiants = false -- Proactively hop away from any server containing a strictly bigger giant snake
OPT.serverHunter = false -- Smart Server Hunter: scan servers -> hunt juicy #2/#3 lobbies -> auto-hop when dead/cleared or unsafe
OPT.hunterDrySec = 40 -- Seconds with no juicy rivals/Dice/Epic+ gifts before Server Hunter hops to a fresh populated server
OPT.giftRadius = 1600 -- Full-map scan for rare small gifts
OPT.powerupRadius = 450 -- Detour distance for non-gift PowerOrbs
OPT.huntSnakes = true -- Hunt & cut edible bots and real players
OPT.snipeBigTails = true -- Opportunistically bite safe tail segments of larger snakes
OPT.alwaysBoostSmart = true -- Always boost on straightaways for max growth speed
OPT.smartTurnBrake = true -- Release boost during sharp close-range turns so we NEVER orbit targets!
OPT.antiCornerRing = true -- Use Arena-Ring + Multi-Threat Pincer Rollout Evasion
OPT.avoidCornerTraps = true -- Reject targets deeper toward a wall/corner than a nearby giant threat
OPT.autoLogRounds = true -- Append every completed round + 10s death black-box replay to MergeIO_Logs/rounds.json
OPT.snakeAggression = 7 -- 1..10 hunt preference for high-tier prey snakes
OPT.sizePriority = 8 -- 1..10 prioritizes largest cubes/snakes over smaller ones
OPT.fleeRadius = 95 -- Base surface-to-surface gap (studs) to trigger evasion
OPT.scanRadius = 420 -- Max floor cube scan radius

ST.currentTarget = nil
ST.currentTargetIsSnake = false
ST.currentTargetKind = "none"
ST.currentHeading = nil
ST.prevHeadPos = nil
ST.prevHeadT = 0
ST.mySpeed = 52
ST.targetDebugText = "Target: idle"
ST.lastExactRatio = 0

-- Flee state, hysteresis & arena-ring orbit commitment
ST.isFleeingState = false
ST.fleeLockUntil = 0
ST.lastFleeDir = nil
ST.orbitSign = 0
ST.jukeSide = 0
ST.jukeUntil = 0

-- Anti-circle & unreachable-target tracking
C.unreachableTargets = setmetatable({}, { __mode = "k" }) -- [part] = expireTime
ST.lockPart = nil
ST.lockIsSnake = false
ST.lockStartT = 0
ST.lockBestDist = 1e9
ST.lockLastProgressT = 0
ST.lockIsPickup = false
ST.lockIsTopRival = false
ST.lockPickupRoot = nil
ST.lockTouchStartT = 0
C.pickupTouchedAt = setmetatable({}, { __mode = "k" }) -- [part/root] = firstTouchClock (NEVER resets on overshoot!)
C.pickupMissCount = setmetatable({}, { __mode = "k" }) -- [part/root] = consecutive miss count for exponential backoff
ST.lastKnownMyExact = nil
ST.lastDashUseT = 0
ST.lastPerkCheckT = 0
ST.perkPickerBusy = false
ST.perksPickedCount = 0
ST.lastPerkPickedName = "none"
ST.activePerkReady = false
ST.activePerkName = "none"
ST.wheelSpinsUsed = 0
ST.gemUpgradesBought = 0
C.diceKillStartedAt = setmetatable({}, { __mode = "k" }) -- [dicePart] = clock when Kill-Before-Dice started
ST.bailoutInProgress = false
ST.bailoutStartedT = 0
ST.bailoutKicked = false
ST.bailoutReason = nil
ST.emergencyZeroSafeStartT = 0
ST.serverJoinClock = os.clock()
ST.lastHunterActionT = os.clock()
ST.lastHunterEvalT = 0
ST.lastServerFetchT = 0
ST.serverHunterStatus = "Server: idle"
ST.teleportFailConn = nil
C.serverPool = {}
C.visitedServers = {}
ST.currentTargetRoot = nil
ST.currentTargetRivalRank = 0
ST.bypassSide = 0 -- +1 left, -1 right commitment for shortest-tangent obstacle navigation
ST.bypassTargetPart = nil

-- Live Leaderboard Strategy State ("KING" when #1, "CLIMB" when #2+)
ST.currentStrategyMode = "CLIMB"
ST.currentLeaderboardRank = 0
C.hudLeaderboardCache = { t = 0, myRank = nil, topNames = {} }
C.diceUiCache = { t = 0, active = false }

-- v15.0 Live Diagnostics & Performance Telemetry State
ST.currentTargetLabel = ""
ST.lockPickupKind = "none"
ST.lockPickupLabel = ""
ST.lockPickupY = 0
ST.lastFps = 60
ST.windowMaxDtMs = 0
ST.lastNeckGap = 999
ST.lastRealNeckGap = 999
ST.lastRealTailGap = 999
ST.fastPursuerStartT = 0
ST.relentlessChaseStartT = 0
ST.inCombatUntil = 0
ST.prevMySegCount = 0
ST.lastDryRunLogT = 0
ST.questsClaimedCount = 0
ST.questClaimBusy = false
ST.lastQuestCheckT = 0
ST.questBackoffUntil = 0
ST.perkLockedAtLevel = -1
ST.perkLockedUntil = 0
C.giftBtnBlacklist = setmetatable({}, { __mode = "k" })
ST.wasInLobby = false
ST.lobbyStatus = "Lobby: idle"
ST.lobbyPortalCache = { t = 0, pos = nil, part = nil, label = nil }
ST.lobbyNearPortalSince = 0
ST.lastPopupDismissT = 0
C.lastRolloutDiag = { safe = 24, wall = 0, threat = 0 }

-- v17.0 User Intervention & Real-Time Live Round Logger State
ST.userControlling = false
ST.userReason = nil
ST.userOverrideStartT = 0
ST.lastUserInputT = 0
ST.lastUserInputKind = nil
ST.wasBotPaused = true
ST.diceUiWasActiveOnLock = false
ST.inputBeganConn = nil
ST.inputChangedConn = nil
ST.appendSupported = (type(appendfile) == "function")
ST.liveLinesWritten = 0
ST.liveLastFlushT = 0
ST.liveLastTickLogT = 0
ST.liveFileReady = false
ST.zipBusy = false
ST.zipDirty = false
ST.lastZipClock = 0
ST.lastZipBytes = 0
ST.lastZipRawBytes = 0
ST.lastZipError = nil
ST.lastZipMode = "none"
ST.zipBinaryBlocked = false
C.livePendingLines = {}
C.liveAllLines = {}
C.trailBuf = {}
ST.lastTrailT = 0
ST.antiCircleUntil = 0
ST.antiCircleDir = nil

-- Real-time unfrozen velocity cache for enemy snake segments (samples at >= 0.045s windows!)
C.segVelCache = setmetatable({}, { __mode = "k" }) -- [part] = { x, z, vx, vz, t, samples }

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
C.trueBounds = {
	valid = false,
	minX = 1e9,
	maxX = -1e9,
	minZ = 1e9,
	maxZ = -1e9,
	lastScanT = 0,
}

function F.updateTrueArenaBounds(me)
	local now = os.clock()
	if C.trueBounds.valid and (now - C.trueBounds.lastScanT) < 1.5 then
		return
	end
	local v = F.view()
	if not v then
		return
	end
	C.trueBounds.lastScanT = now

	local minX, maxX = C.trueBounds.minX, C.trueBounds.maxX
	local minZ, maxZ = C.trueBounds.minZ, C.trueBounds.maxZ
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
		C.trueBounds.minX = minX
		C.trueBounds.maxX = maxX
		C.trueBounds.minZ = minZ
		C.trueBounds.maxZ = maxZ
		C.trueBounds.valid = true
	end
end

-- =========================================================
-- WALL RAYCASTING & DYNAMIC ARENA GEOMETRY
-- =========================================================
function F.isPointBlocked(w, x, z, half)
	if not w then
		return false
	end
	local ok, bl = pcall(Move.blocked, w, x, z, half)
	return ok and bl == true
end

function F.isSegmentBlockedByWall(w, ax, az, bx, bz, half, stopEarly)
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
	local step = math.max(7, half * 1.1)
	local d = step
	while d <= maxCheck do
		if F.isPointBlocked(w, ax + ux * d, az + uz * d, half) then
			return true
		end
		d = d + step
	end
	if F.isPointBlocked(w, ax + ux * maxCheck, az + uz * maxCheck, half) then
		return true
	end
	return false
end

function F.wallClearance(w, x, z, dir, half, maxDist)
	if not w then
		return maxDist
	end
	local step = math.max(5, half * 0.95)
	local d = step
	while d <= maxDist do
		if F.isPointBlocked(w, x + dir.X * d, z + dir.Z * d, half) then
			return d - step
		end
		d = d + step
	end
	return maxDist
end

function F.wallClearanceLong(w, x, z, rx, rz, half, maxDist)
	if not w then
		return maxDist
	end
	local fineEnd = math.min(90, maxDist)
	local d = 10
	while d <= fineEnd do
		if F.isPointBlocked(w, x + rx * d, z + rz * d, half) then
			return math.max(0, d - 10)
		end
		d = d + 10
	end
	if maxDist <= fineEnd then
		return maxDist
	end
	d = fineEnd + 32
	while d <= maxDist do
		if F.isPointBlocked(w, x + rx * d, z + rz * d, half) then
			return math.max(fineEnd, d - 32)
		end
		d = d + 32
	end
	return maxDist
end

C.arenaCache = { t = 0, x = 0, z = 0, data = nil }
function F.getArenaGeometry(w, mpX, mpZ, myHalf, me)
	F.updateTrueArenaBounds(me)

	local now = os.clock()
	if C.arenaCache.data and (now - C.arenaCache.t) < 0.10 then
		local movedSq = (mpX - C.arenaCache.x) ^ 2 + (mpZ - C.arenaCache.z) ^ 2
		if movedSq < (18 * 18) then
			return C.arenaCache.data
		end
	end

	local probeMax = C.trueBounds.valid and 260 or 680
	local clr = {}
	local ox, oz = 0, 0
	local minLocalWall = probeMax
	for i = 1, 8 do
		local r = RAYS_8[i]
		local c = F.wallClearanceLong(w, mpX, mpZ, r.x, r.z, myHalf, probeMax)
		clr[i] = c
		ox = ox + r.x * c
		oz = oz + r.z * c
		if c < minLocalWall then
			minLocalWall = c
		end
	end

	local cxEst, czEst, arenaHX, arenaHZ
	if C.trueBounds.valid then
		local pad = 16
		cxEst = (C.trueBounds.minX + C.trueBounds.maxX) * 0.5
		czEst = (C.trueBounds.minZ + C.trueBounds.maxZ) * 0.5
		arenaHX = math.max(150, (C.trueBounds.maxX - C.trueBounds.minX) * 0.5 + pad)
		arenaHZ = math.max(150, (C.trueBounds.maxZ - C.trueBounds.minZ) * 0.5 + pad)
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
		fromTrueBounds = C.trueBounds.valid,
	}
	C.arenaCache = { t = now, x = mpX, z = mpZ, data = data }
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

C.livePickupRegistry = setmetatable({}, { __mode = "k" })
C.discoveredPickupsMap = {}
C.discoveredPickupsList = {}
C.pickupCache = { t = 0, dice = {}, gifts = {}, powerups = {} }
ST.pickupAddedConn = nil

function F.strMatchesAny(s, list)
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

function F.readAllGuiTexts(inst)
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

function F.readAttrSummary(inst)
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

function F.hasPaidCostAttr(attrs)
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

function F.inspectPickupVisuals(obj)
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
		local pivotPos = nil
		if obj.PrimaryPart then
			pivotPos = obj.PrimaryPart.Position
		else
			local okPiv, cf = pcall(function()
				return obj:GetPivot()
			end)
			if okPiv and cf then
				pivotPos = cf.Position
			end
		end
		if corePart then
			pos = corePart.Position
			-- Prefer Model's true XZ pivot/PrimaryPart center when close to corePart so tilted visual meshes don't skew center hits
			if pivotPos then
				local offXZ = math.sqrt((pivotPos.X - pos.X) ^ 2 + (pivotPos.Z - pos.Z) ^ 2)
				if offXZ <= 18 then
					pos = Vector3.new(pivotPos.X, math.min(pos.Y, pivotPos.Y), pivotPos.Z)
				end
			end
			horizDim = math.max(corePart.Size.X, corePart.Size.Z)
			vertDim = corePart.Size.Y
			mainColor = corePart.Color
		elseif pivotPos then
			pos = pivotPos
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

	local labelRaw, labelLower, hasGui = F.readAllGuiTexts(obj)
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

function F.scoreGiftRarity(nameLower, labelLower, attrHint, color)
	local combined = (nameLower or "") .. " " .. (labelLower or "") .. " " .. (attrHint or "")
	for _, rule in ipairs(GIFT_RARITY_RULES) do
		if F.strMatchesAny(combined, rule.patterns) then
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

function F.recordDiscoveredPickup(kind, obj, labelRaw, pos, rarityTier)
	if #C.discoveredPickupsList >= 60 then
		return
	end
	local okFull, fullPath = pcall(function()
		return obj:GetFullName()
	end)
	local key = kind .. "|" .. (obj.Name or "?") .. "|" .. (labelRaw or "")
	if C.discoveredPickupsMap[key] then
		return
	end
	C.discoveredPickupsMap[key] = true
	C.discoveredPickupsList[#C.discoveredPickupsList + 1] = {
		kind = kind,
		name = obj.Name,
		class = obj.ClassName,
		label = labelRaw ~= "" and labelRaw or nil,
		rarity = rarityTier,
		path = okFull and fullPath or obj.Name,
		x = F.round1(pos.X),
		z = F.round1(pos.Z),
	}
end

function F.isInPlayableArena(pos, mpY)
	if not pos then
		return false, "no_pos"
	end
	if pos.Y <= -350 then
		return false, "pooled_underground"
	end
	-- Ignore drops still falling high in the sky OR far below us when we are still up in spawn (e.g. myY=251)!
	if pos.Y > math.max(mpY + 16, 24) then
		return false, "falling_midair"
	end
	if (mpY - pos.Y) > 26 then
		return false, "below_spawn_plane"
	end
	if C.trueBounds.valid then
		local pad = 95
		if pos.X < (C.trueBounds.minX - pad) or pos.X > (C.trueBounds.maxX + pad)
			or pos.Z < (C.trueBounds.minZ - pad) or pos.Z > (C.trueBounds.maxZ + pad)
		then
			return false, "outside_arena"
		end
	end
	return true, nil
end

-- Checks EVERY ancestor GuiObject.Visible & ScreenGui.Enabled so hidden popup templates NEVER false-trigger!
function F.isGuiTrulyVisible(inst)
	local cur = inst
	while cur and cur ~= LP do
		if cur:IsA("GuiObject") then
			if not cur.Visible then
				return false
			end
		elseif cur:IsA("LayerCollector") then
			if not cur.Enabled then
				return false
			end
			return true
		end
		cur = cur.Parent
	end
	return true
end

-- Detects if the Dice roll/growing popup is ACTUALLY visible on screen right now
function F.isDiceRollingUiActive()
	local now = os.clock()
	if (now - C.diceUiCache.t) < 0.15 then
		return C.diceUiCache.active
	end
	C.diceUiCache.t = now
	local active = false
	pcall(function()
		for _, desc in ipairs(MS:GetDescendants()) do
			if desc:IsA("TextLabel") and desc.Visible then
				local txt = desc.Text
				if type(txt) == "string" and txt ~= "" then
					local low = txt:lower()
					if low:find("dice %- growing") or low:find("rolling%.%.%.") or low == "re-roll" then
						if F.isGuiTrulyVisible(desc) and desc.AbsoluteSize.X > 2 and desc.AbsoluteSize.Y > 2 then
							active = true
							break
						end
					end
				end
			end
		end
	end)
	C.diceUiCache.active = active
	return active
end

-- Verifies whether a pickup is still physically present and claimable on the floor
function F.isPickupStillPresent(part, root, kind)
	if not part or not part.Parent then
		return false
	end
	if root and not root.Parent then
		return false
	end
	local okP, pos = pcall(function()
		return part.Position
	end)
	if not okP or not pos or pos.Y <= -350 then
		return false
	end
	if kind == "dice" and F.isDiceRollingUiActive() then
		return false
	end
	local vis = F.inspectPickupVisuals(root or part)
	if not vis or not vis.visible then
		return false
	end
	return true
end

-- Classify an item inside Workspace.GiftDrops:
--   -> "dice" if FREE white DiceNormal (skips DiceGolden, DicePink, paid dice)
--   -> "gift" if FREE small gift (GiftEpic, GiftRare, GiftCommon, small red/blue gift, etc.)
function F.classifyGiftDrop(obj, mpY)
	local nLow = obj.Name:lower()
	local vis = F.inspectPickupVisuals(obj)
	if not vis or not vis.part then
		return nil, "no_part"
	end
	local inArena, arenaReason = F.isInPlayableArena(vis.pos, mpY)
	if not inArena then
		return nil, arenaReason
	end
	if not vis.visible then
		return nil, "invisible"
	end
	if vis.labelLower ~= "" and F.strMatchesAny(vis.labelLower, PAID_TEXT_KEYWORDS) then
		return nil, "paid_text"
	end
	local attrs, attrHint = F.readAttrSummary(obj)
	if F.hasPaidCostAttr(attrs) then
		return nil, "paid_attr"
	end

	-- 1. Check Dice (ONLY free white DiceNormal; strictly skip DiceGolden / DicePink / paid dice!)
	if nLow:find("dice") then
		if F.strMatchesAny(nLow, PAID_DICE_PATTERNS) then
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
		local rTier, rName = F.scoreGiftRarity(nLow, vis.labelLower, attrHint, vis.color)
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
function F.classifyPowerOrb(obj, mpY)
	if not (obj:IsA("BasePart") or obj:IsA("Model")) then
		return nil, "not_part_or_model"
	end
	local nPreLow = obj.Name:lower()
	-- Skip ground decorative rings (PowerOrbs.Ring) — not pickups!
	if nPreLow == "ring" or nPreLow:find("ring") then
		return nil, "visual_ring_ignored"
	end
	local vis = F.inspectPickupVisuals(obj)
	if not vis or not vis.part then
		return nil, "no_part"
	end
	local inArena, arenaReason = F.isInPlayableArena(vis.pos, mpY)
	if not inArena then
		return nil, arenaReason
	end
	if not vis.visible then
		return nil, "invisible"
	end
	if vis.labelLower ~= "" and F.strMatchesAny(vis.labelLower, PAID_TEXT_KEYWORDS) then
		return nil, "paid_text"
	end
	local attrs, attrHint = F.readAttrSummary(obj)
	if F.hasPaidCostAttr(attrs) then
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
		local rTier, rName = F.scoreGiftRarity(nLow, dispLow, attrHint, vis.color)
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
	local rTier, rName = F.scoreGiftRarity(nLow, dispLow, attrHint, vis.color)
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

function F.installPickupWatcher()
	if ST.pickupAddedConn then
		return
	end
	ST.pickupAddedConn = workspace.DescendantAdded:Connect(function(desc)
		if not ST.alive then
			return
		end
		local par = desc.Parent
		if not par then
			return
		end
		local pName = par.Name
		if pName == "GiftDrops" or pName == "PowerOrbs" then
			C.livePickupRegistry[desc] = true
			C.pickupCache.t = 0
		end
	end)
end

function F.scanWorldPickups(me)
	local now = os.clock()
	if not OPT.targetDice and not OPT.targetGifts and not OPT.targetPowerups then
		return {}, {}, {}
	end
	if now - C.pickupCache.t < 0.16 then
		return C.pickupCache.dice, C.pickupCache.gifts, C.pickupCache.powerups
	end

	local mpY = me.Position.Y
	local diceList = {}
	local giftList = {}
	local powerupList = {}
	local seen = {}

	-- 1. Scan Workspace.GiftDrops -> Free DiceNormal [P1] & Small Gifts [P2]
	if OPT.targetDice or OPT.targetGifts then
		local giftDrops = workspace:FindFirstChild("GiftDrops")
		if giftDrops then
			for _, ch in ipairs(giftDrops:GetChildren()) do
				if not seen[ch] then
					seen[ch] = true
					local entry = F.classifyGiftDrop(ch, mpY)
					if entry then
						if entry.kind == "dice" and OPT.targetDice then
							F.recordDiscoveredPickup("dice", ch, entry.label, Vector3.new(entry.x, entry.y, entry.z), entry.rarity)
							diceList[#diceList + 1] = entry
						elseif entry.kind == "gift" and OPT.targetGifts then
							F.recordDiscoveredPickup("gift", ch, entry.label, Vector3.new(entry.x, entry.y, entry.z), entry.rarity)
							giftList[#giftList + 1] = entry
						end
					end
				end
			end
		end
	end

	-- 2. Scan Workspace.PowerOrbs -> Any gift orbs promote to [P2], other orbs go to [P3]
	if OPT.targetGifts or OPT.targetPowerups then
		local powerOrbs = workspace:FindFirstChild("PowerOrbs")
		if powerOrbs then
			local function handleOrb(obj)
				if seen[obj] then
					return
				end
				seen[obj] = true
				local entry = F.classifyPowerOrb(obj, mpY)
				if not entry then
					return
				end
				if entry.kind == "gift" and OPT.targetGifts then
					F.recordDiscoveredPickup("gift", obj, entry.label, Vector3.new(entry.x, entry.y, entry.z), entry.rarity)
					giftList[#giftList + 1] = entry
				elseif entry.kind == "powerup" and OPT.targetPowerups then
					F.recordDiscoveredPickup("powerup", obj, entry.label, Vector3.new(entry.x, entry.y, entry.z), entry.rarity)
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

	C.pickupCache.t = now
	C.pickupCache.dice = diceList
	C.pickupCache.gifts = giftList
	C.pickupCache.powerups = powerupList
	return diceList, giftList, powerupList
end

function F.buildWorkspacePickupDebugDump(me)
	local mpY = me and me.Position.Y or 0
	local diceList, giftList, powerupList = {}, {}, {}
	if me then
		C.pickupCache.t = 0
		diceList, giftList, powerupList = F.scanWorldPickups(me)
	end

	local function summarizeEntry(e)
		return {
			kind = e.kind,
			label = e.label,
			rarity = e.rarity,
			rarityName = e.rarityName,
			x = F.round1(e.x),
			y = F.round1(e.y),
			z = F.round1(e.z),
			sz = F.round1(e.sz),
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
			local entry, reason = F.classifyGiftDrop(ch, mpY)
			local vis = F.inspectPickupVisuals(ch)
			local attrs = F.readAttrSummary(ch)
			giftDropsRaw[#giftDropsRaw + 1] = {
				name = ch.Name,
				class = ch.ClassName,
				acceptedKind = entry and entry.kind or nil,
				rarity = entry and entry.rarity or nil,
				reason = reason,
				label = vis and vis.labelRaw or nil,
				pos = vis and { x = F.round1(vis.pos.X), y = F.round1(vis.pos.Y), z = F.round1(vis.pos.Z) } or nil,
				horizDim = vis and F.round1(vis.horizDim) or nil,
				color = vis and vis.color and { F.round2(vis.color.R), F.round2(vis.color.G), F.round2(vis.color.B) } or nil,
				attrs = attrs,
			}
		end
	end

	local powerOrbsRaw = {}
	local po = workspace:FindFirstChild("PowerOrbs")
	if po then
		for i, ch in ipairs(po:GetChildren()) do
			if i > 20 then break end
			local entry, reason = F.classifyPowerOrb(ch, mpY)
			local vis = F.inspectPickupVisuals(ch)
			local attrs = F.readAttrSummary(ch)
			powerOrbsRaw[#powerOrbsRaw + 1] = {
				name = ch.Name,
				class = ch.ClassName,
				acceptedKind = entry and entry.kind or nil,
				rarity = entry and entry.rarity or nil,
				reason = reason,
				label = vis and vis.labelRaw or nil,
				pos = vis and { x = F.round1(vis.pos.X), y = F.round1(vis.pos.Y), z = F.round1(vis.pos.Z) } or nil,
				horizDim = vis and F.round1(vis.horizDim) or nil,
				color = vis and vis.color and { F.round2(vis.color.R), F.round2(vis.color.G), F.round2(vis.color.B) } or nil,
				attrs = attrs,
			}
		end
	end

	return {
		scriptVersion = CONFIG.SCRIPT_VERSION,
		strategyMode = ST.currentStrategyMode,
		leaderboardRank = ST.currentLeaderboardRank,
		hudLeaderboard = C.hudLeaderboardCache.topNames,
		detectedDiceNow = diceOut,
		detectedGiftsNow = giftOut,
		detectedPowerupsNow = powOut,
		giftDropsRaw = giftDropsRaw,
		powerOrbsRaw = powerOrbsRaw,
		discoveredThisSession = C.discoveredPickupsList,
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

function F.steerFastestToPoint(me, myStableSz, targetPart, goalPos, threatSnakes, threatHeads)
	local w = genv.MERGE_WORLD
	local mp = me.Position
	local mpX, mpZ = mp.X, mp.Z
	local gx, gz = goalPos.X, goalPos.Z
	local dx, dz = gx - mpX, gz - mpZ
	local dist = math.sqrt(dx * dx + dz * dz)
	if dist < 0.05 then
		return ST.currentHeading
	end
	local ux, uz = dx / dist, dz / dist
	local rawDir = Vector3.new(ux, 0, uz)

	if targetPart ~= ST.bypassTargetPart then
		ST.bypassTargetPart = targetPart
		ST.bypassSide = 0
	end

	if not w then
		return rawDir
	end

	local myHalf = (myStableSz or me.Size.X) * 0.5 + 1.5
	local stopEarly = math.min(dist * 0.35, myHalf * 0.65 + 4)

	-- 1. If the direct line to goal is completely wall-free -> fly 100% straight!
	if not F.isSegmentBlockedByWall(w, mpX, mpZ, gx, gz, myHalf, stopEarly) then
		ST.bypassSide = 0
		return rawDir
	end

	-- 2. Obstacle blocks direct line -> find shortest-total-length tangent around left (+1) vs right (-1)
	local hitD = F.wallClearanceLong(w, mpX, mpZ, ux, uz, myHalf, math.min(dist, 210))
	local baseAng = math.atan2(uz, ux)
	local maxProbe = math.max(20, math.min(dist, 185))
	local minProbe = math.min(65, maxProbe)
	local probeLen = math.clamp(hitD + myHalf + 34, minProbe, maxProbe)

	local bestCost = 1e18
	local bestDir = nil
	local bestSide = ST.bypassSide

	for _, side in ipairs({ 1, -1 }) do
		for _, angOff in ipairs(BYPASS_ANGLES_RAD) do
			local ang = baseAng + side * angOff
			local rx, rz = math.cos(ang), math.sin(ang)
			local clr = F.wallClearanceLong(w, mpX, mpZ, rx, rz, myHalf, probeLen)
			if clr >= math.min(probeLen * 0.80, 48) then
				local stepD = math.min(clr, probeLen)
				local cx, cz = mpX + rx * stepD, mpZ + rz * stepD
				local remD = math.sqrt((gx - cx) ^ 2 + (gz - cz) ^ 2)
				local losClear = not F.isSegmentBlockedByWall(w, cx, cz, gx, gz, myHalf, stopEarly)

				-- Penalize detours that push close to any lethal threat
				local threatPen = 0
				if #threatHeads > 0 then
					for _, th in ipairs(threatHeads) do
						if th.gap < OPT.fleeRadius + 160 then
							local gCorner = math.sqrt((cx - th.x) ^ 2 + (cz - th.z) ^ 2) - (myHalf + th.half)
							if gCorner < OPT.fleeRadius + 25 then
								threatPen = threatPen + (OPT.fleeRadius + 25 - gCorner) * 14
							end
						end
					end
				end

				-- Strong side-commitment (-48 studs) prevents left/right flip-flopping mid-detour!
				local sideBonus = (ST.bypassSide ~= 0 and side == ST.bypassSide) and -48 or 0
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
		ST.bypassSide = bestSide
		return bestDir
	end

	return nil
end

-- =========================================================
-- INTELLIGENT LEADERBOARD RANKER (#1 KING vs #2+ CLIMBER STRATEGY)
-- Cross-checks Top Cubes! HUD leaderboard with live CubeView snake sizes!
-- =========================================================
function F.readHudLeaderboard()
	local now = os.clock()
	if (now - C.hudLeaderboardCache.t) < 0.40 then
		return C.hudLeaderboardCache.myRank, C.hudLeaderboardCache.topNames, C.hudLeaderboardCache.myValue, C.hudLeaderboardCache.topEntries
	end
	C.hudLeaderboardCache.t = now

	local myRank = nil
	local myValue = nil
	local topNames = {}
	local topEntries = {}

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
		if boardRoot and boardRoot.Parent and #boardRoot:GetDescendants() < 12 then
			boardRoot = boardRoot.Parent
		end
		if not boardRoot then
			return
		end

		local myUserLow = LP.Name:lower()
		local myDispLow = LP.DisplayName:lower()
		local nameRows = {}
		local valRows = {}

		for _, desc in ipairs(boardRoot:GetDescendants()) do
			if desc:IsA("TextLabel") and desc.Visible and F.isGuiTrulyVisible(desc) and desc ~= titleLbl then
				local txt = desc.Text
				if type(txt) == "string" and txt ~= "" then
					local clean = txt:gsub("<[^>]+>", ""):match("^%s*(.-)%s*$")
					local low = clean:lower()
					if clean ~= "" and not low:find("top cubes") and not low:match("^%d+$") then
						local parsedVal = F.parseValueText(clean)
						if parsedVal then
							valRows[#valRows + 1] = { y = desc.AbsolutePosition.Y, val = parsedVal, raw = clean }
						else
							nameRows[#nameRows + 1] = { y = desc.AbsolutePosition.Y, name = clean, low = low }
						end
					end
				end
			end
		end

		table.sort(nameRows, function(a, b)
			return a.y < b.y
		end)

		local uniqueRows = {}
		for _, r in ipairs(nameRows) do
			local last = uniqueRows[#uniqueRows]
			if not last or math.abs(r.y - last.y) > 8 then
				uniqueRows[#uniqueRows + 1] = r
			end
		end

		for rankIdx, r in ipairs(uniqueRows) do
			-- Match closest value label on the same Y row (within 22px across mobile/desktop resolutions)
			local bestVal, bestValTxt, bestDY = nil, nil, 22
			for _, vr in ipairs(valRows) do
				local dy = math.abs(vr.y - r.y)
				if dy < bestDY then
					bestDY = dy
					bestVal = vr.val
					bestValTxt = vr.raw
				end
			end
			topNames[rankIdx] = r.name
			topEntries[rankIdx] = { rank = rankIdx, name = r.name, val = bestVal, valText = bestValTxt }
			if r.low == "you" or r.low == myUserLow or r.low == myDispLow then
				myRank = rankIdx
				myValue = bestVal
			end
		end
	end)

	C.hudLeaderboardCache.myRank = myRank
	C.hudLeaderboardCache.myValue = myValue
	C.hudLeaderboardCache.topNames = topNames
	C.hudLeaderboardCache.topEntries = topEntries
	return myRank, topNames, myValue, topEntries
end

-- Assigns live rival rank (2, 3, 4, ...) to every edible snake and selects KING vs CLIMB mode!
function F.updateLeaderboardStrategy(me, myStableSz, threatHeads, preySnakes)
	local hudRank, topNames, _, topEntries = F.readHudLeaderboard()
	local mySize = myStableSz or me.Size.X
	local myExact = F.getMyExactValue(me)

	-- Build fast lookup map of HUD Top Cubes! leaderboard entries by lowercase username
	local hudByName = {}
	if topEntries then
		for _, ent in ipairs(topEntries) do
			if ent.name and ent.name ~= "" then
				hudByName[ent.name:lower()] = ent
			end
		end
	end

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

	-- Match every edible full-prey snake to its true HUD leaderboard rank & exact value!
	local edibleRivals = {}
	if preySnakes then
		for _, sn in ipairs(preySnakes) do
			sn.rivalRank = nil
			sn.hudMatchedRank = nil
			if sn.fullPrey then
				local ownerName = F.readSnakeOwnerName(sn.model)
				sn.ownerName = ownerName
				if ownerName then
					local hudEnt = hudByName[ownerName:lower()]
					if hudEnt then
						sn.hudMatchedRank = hudEnt.rank
						if hudEnt.val and (sn.headSize >= 28.2 or F.isValueConsistentWithSize(hudEnt.val, sn.headSize)) then
							sn.headExact = hudEnt.val
						end
					end
				end
				edibleRivals[#edibleRivals + 1] = sn
			end
		end
	end

	table.sort(edibleRivals, function(a, b)
		if a.hudMatchedRank and b.hudMatchedRank and a.hudMatchedRank ~= b.hudMatchedRank then
			return a.hudMatchedRank < b.hudMatchedRank
		end
		if a.headExact and b.headExact and a.headExact ~= b.headExact then
			return a.headExact > b.headExact
		end
		if a.headExact and not b.headExact then
			return true
		end
		if b.headExact and not a.headExact then
			return false
		end
		return a.headSize > b.headSize
	end)

	local worldRank = biggerCount + 1
	local effectiveRank
	if hudRank then
		effectiveRank = math.max(hudRank, worldRank)
	elseif topNames and #topNames >= 2 then
		-- HUD "Top Cubes!" is visible and we aren't on it -> definitely NOT #1 (prevents streaming-out false KING mode!)
		effectiveRank = math.max(#topNames + 1, worldRank)
	else
		effectiveRank = worldRank
	end
	ST.currentLeaderboardRank = effectiveRank

	local rankBase = (effectiveRank == 1) and 1 or effectiveRank
	for idx, sn in ipairs(edibleRivals) do
		sn.rivalRank = sn.hudMatchedRank or (rankBase + idx)
	end

	local isKing = OPT.smartLeaderboardStrategy
		and (effectiveRank == 1)
		and (biggerCount == 0)
		and (#edibleRivals > 0)

	ST.currentStrategyMode = isKing and "KING" or "CLIMB"
	return isKing, effectiveRank, edibleRivals, topNames
end

-- =========================================================

-- =========================================================
-- DEATH-PROOF EMERGENCY BAILOUT & SMART SERVER HUNTER (v19.0)
-- Pre-caches public servers in background (0ms lag on escape!),
-- hops immediately when doomed, hard-disconnects (LP:Kick) as last-ms fail-safe,
-- and supports Smart Server Hunting (hop populated lobbies -> kill #2/#3 -> auto-hop when cleared/unsafe).
-- =========================================================
function F.loadVisitedServers()
	if not ST.fsSupported then
		return
	end
	pcall(function()
		if type(isfile) == "function" and isfile(CONFIG.VISITED_SERVERS_FILE) then
			local raw = readfile(CONFIG.VISITED_SERVERS_FILE)
			local parsed = HttpService:JSONDecode(raw)
			if type(parsed) == "table" then
				local nowUnix = os.time()
				for jid, exp in pairs(parsed) do
					if type(exp) == "number" and exp > nowUnix then
						C.visitedServers[tostring(jid)] = exp
					end
				end
			end
		end
	end)
end

function F.markServerVisited(jobId, cooldownSec)
	if not jobId or jobId == "" then
		return
	end
	C.visitedServers[tostring(jobId)] = os.time() + (cooldownSec or 1200)
	if not ST.fsSupported then
		return
	end
	pcall(function()
		if type(isfolder) == "function" and type(makefolder) == "function" then
			if not isfolder(CONFIG.LOG_FOLDER) then
				makefolder(CONFIG.LOG_FOLDER)
			end
		end
		writefile(CONFIG.VISITED_SERVERS_FILE, HttpService:JSONEncode(C.visitedServers))
	end)
end

function F.saveHandoffState(reason)
	if not ST.fsSupported then
		return
	end
	pcall(function()
		if type(isfolder) == "function" and type(makefolder) == "function" then
			if not isfolder(CONFIG.LOG_FOLDER) then
				makefolder(CONFIG.LOG_FOLDER)
			end
		end
		writefile(CONFIG.HANDOFF_FILE, HttpService:JSONEncode({
			savedAt = os.time(),
			reason = reason or "hop",
			godFarm = OPT.godFarm,
			autoEnterPortal = OPT.autoEnterPortal,
			autoMinimizeMenu = OPT.autoMinimizeMenu,
			autoClaimQuests = OPT.autoClaimQuests,
			antiAfk = OPT.antiAfk,
			serverHunter = OPT.serverHunter,
			hopAwayFromGiants = OPT.hopAwayFromGiants,
			emergencyBailout = OPT.emergencyBailout,
			bailoutAllowKick = OPT.bailoutAllowKick,
		}))
	end)
end

function F.consumeHandoffState()
	if not ST.fsSupported then
		return nil
	end
	local out = nil
	pcall(function()
		if type(isfile) == "function" and isfile(CONFIG.HANDOFF_FILE) then
			local raw = readfile(CONFIG.HANDOFF_FILE)
			local parsed = HttpService:JSONDecode(raw)
			-- Only honor handoff from the last 90 seconds (fresh teleport!)
			if type(parsed) == "table" and type(parsed.savedAt) == "number" and (os.time() - parsed.savedAt) <= 90 then
				out = parsed
			end
			writefile(CONFIG.HANDOFF_FILE, "{}")
		end
	end)
	return out
end

function F.queueSelfOnTeleport()
	if not OPT.bailoutAutoReload then
		return false
	end
	local qfn = queue_on_teleport
		or queueonteleport
		or (syn and syn.queue_on_teleport)
		or (fluxus and fluxus.queue_on_teleport)
	if type(qfn) ~= "function" then
		return false
	end
	local loaderCode = ('task.wait(2); assert(loadstring(game:HttpGet("%s?t=" .. os.time())))()'):format(CONFIG.GITHUB_RAW_URL)
	local ok = pcall(qfn, loaderCode)
	return ok == true
end

function F.refreshServerPool(force)
	local now = os.clock()
	if not force and (now - ST.lastServerFetchT) < 35 then
		return #C.serverPool
	end
	ST.lastServerFetchT = now

	local ok, res = pcall(function()
		return HttpService:JSONDecode(
			game:HttpGet(
				("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Desc&limit=100&excludeFullGames=true"):format(
					game.PlaceId
				)
			)
		)
	end)
	if not (ok and res and type(res.data) == "table") then
		return #C.serverPool
	end

	local nowUnix = os.time()
	local fresh = {}
	local fallback = {}
	for _, sv in ipairs(res.data) do
		if type(sv) == "table" and sv.id and sv.id ~= game.JobId and (sv.playing or 0) < (sv.maxPlayers or 1) then
			local entry = {
				id = sv.id,
				playing = sv.playing or 0,
				maxPlayers = sv.maxPlayers or 20,
				ping = sv.ping or 999,
			}
			local visExp = C.visitedServers[sv.id]
			if not (visExp and visExp > nowUnix) then
				fresh[#fresh + 1] = entry
			else
				fallback[#fallback + 1] = entry
			end
		end
	end

	-- Sort by high player count (best target density for Server Hunter) & low ping!
	local function cmpServers(a, b)
		if a.playing ~= b.playing then
			return a.playing > b.playing
		end
		return a.ping < b.ping
	end
	table.sort(fresh, cmpServers)
	table.sort(fallback, cmpServers)

	C.serverPool = #fresh > 0 and fresh or fallback
	return #C.serverPool
end

function F.popBestServer(preferPopulated)
	if #C.serverPool == 0 then
		return nil
	end
	local pickIdx
	if preferPopulated then
		-- Pick randomly among top 5 most populated unvisited servers to avoid colliding with same server
		pickIdx = math.random(1, math.min(5, #C.serverPool))
	else
		-- Emergency bailout: pick a server with comfortable headroom and low ping
		pickIdx = math.random(1, math.min(10, #C.serverPool))
	end
	local sv = table.remove(C.serverPool, pickIdx)
	return sv
end

function F.hardDisconnectNow(reasonMsg)
	if ST.bailoutKicked then
		return
	end
	ST.bailoutKicked = true
	pcall(Ctl.force, nil)
	pcall(Ctl.press, "boost", false)
	pcall(F.appendLiveLine, {
		kind = "event",
		type = "emergency_disconnect",
		reason = tostring(reasonMsg or "doomed"),
	}, false, nil, true)
	pcall(F.finalizeAndSaveRound, "emergency_disconnect", true)
	pcall(F.flushLiveTelemetry, true)
	pcall(F.scheduleTelemetryZip, true, true)
	pcall(function()
		LP:Kick("Merge.io Emergency Escape (Size Saved): " .. tostring(reasonMsg or "threat too close"))
	end)
end

-- Executes instant Server Hop (from pre-cached pool) with instant LP:Kick fallback if no server or teleport errors!
function F.executeServerHopOrDisconnect(reason, preferPopulated, allowKickFallback)
	if ST.bailoutInProgress then
		return
	end
	ST.bailoutInProgress = true
	ST.bailoutStartedT = os.clock()
	ST.bailoutReason = reason

	F.markServerVisited(game.JobId, 1200)
	F.saveHandoffState(reason)
	pcall(F.flushLiveTelemetry, true)
	pcall(F.scheduleTelemetryZip, true, true)
	F.queueSelfOnTeleport()

	pcall(F.appendLiveLine, {
		kind = "event",
		type = "server_hop_triggered",
		reason = tostring(reason),
		cachedServers = #C.serverPool,
		rank = ST.currentLeaderboardRank,
	}, false, nil, true)

	local sv = F.popBestServer(preferPopulated)
	if not sv then
		if allowKickFallback then
			F.hardDisconnectNow(reason .. " (no cached servers)")
		else
			ST.bailoutInProgress = false
			F.N("Server Hunter", "No servers cached yet — refreshing...")
			task.spawn(F.refreshServerPool, true)
		end
		return
	end

	F.markServerVisited(sv.id, 600)
	F.N("Server Escape", ("Hopping (%s) -> %d/%d players"):format(tostring(reason), sv.playing, sv.maxPlayers))

	local okTp, errTp = pcall(function()
		TeleportService:TeleportToPlaceInstance(game.PlaceId, sv.id, LP)
	end)
	if not okTp then
		if allowKickFallback then
			F.hardDisconnectNow(reason .. " (tp error: " .. tostring(errTp):sub(1, 50) .. ")")
		else
			ST.bailoutInProgress = false
		end
	end
end

function F.installTeleportFailSafe()
	if ST.teleportFailConn then
		return
	end
	ST.teleportFailConn = TeleportService.TeleportInitFailed:Connect(function(player, result, errMsg)
		if player ~= LP then
			return
		end
		if ST.bailoutInProgress then
			local nextSv = F.popBestServer(false)
			if nextSv then
				pcall(function()
					TeleportService:TeleportToPlaceInstance(game.PlaceId, nextSv.id, LP)
				end)
			elseif OPT.emergencyBailout and ST.isFleeingState then
				F.hardDisconnectNow("teleport_failed: " .. tostring(result))
			else
				ST.bailoutInProgress = false
			end
		end
	end)
end

-- PRE-COMBAT EMERGENCY ESCAPE (v24.0):
-- Merge.io destroys your snake if you leave AFTER a killer bites your tail ("You left in combat").
-- Stage 1 therefore hops EARLY — before ANY tail cube is touched — using real head+tail distance + sustained 2x-speed & relentless-chase timers!
function F.checkEmergencyBailout(me, myStableSz, evadeTag, closestGap, threatHeads)
	if not OPT.emergencyBailout then
		ST.emergencyZeroSafeStartT = 0
		ST.fastPursuerStartT = 0
		ST.relentlessChaseStartT = 0
		return false
	end

	-- Don't kick/hop tiny starter snakes (< 1M / sz < 9.0) — they regrow in seconds and shouldn't interrupt overnight AFK!
	if OPT.bailoutSkipTiny then
		local mySz = myStableSz or (me and me.Size.X) or 0
		local myEx = ST.lastKnownMyExact
		if mySz < 8.95 and (not myEx or myEx < 1e6) then
			ST.emergencyZeroSafeStartT = 0
			ST.fastPursuerStartT = 0
			ST.relentlessChaseStartT = 0
			return false
		end
	end

	local now = os.clock()
	-- CRITICAL FIX (v27.0): Compute worstGap STRICTLY from threat HEADS — NEVER from harmless body/tail segments!
	-- (In Round #8, passing 6.8 studs from a giant's tail while its HEAD was 243.6 studs away falsely triggered contact_gap!)
	local worstGap = 1e9
	local worstEffGap = 1e9
	local worstSpd = 0
	local worstClosing = 0
	local fasterKiller = false

	for _, th in ipairs(threatHeads) do
		if th.gap < worstGap then
			worstGap = th.gap
		end
		if th.effGap < worstEffGap then
			worstEffGap = th.effGap
		end
		if th.gap < 150 and th.closing > worstClosing then
			worstClosing = th.closing
			worstSpd = th.spd
		end
		-- Classify as faster 2x-speed pursuer when inside 130 studs and genuinely closing fast (> 1.24x our speed)
		if th.gap < 130 and th.spd > ST.mySpeed * 1.24 and th.closing > 30 then
			fasterKiller = true
		end
	end

	local safeRays = C.lastRolloutDiag.safe
	local realNeck = ST.lastRealNeckGap
	local realTail = ST.lastRealTailGap
	local alreadyInCombat = (now < ST.inCombatUntil)

	-- Track sustained 2x-speed pursuit (0.25s persistence cleanly filters out 1-frame Dash spikes while catching real 2x speed BEFORE tail bite!)
	if fasterKiller then
		if ST.fastPursuerStartT == 0 then
			ST.fastPursuerStartT = now
		end
	else
		ST.fastPursuerStartT = 0
	end
	local fastDur = ST.fastPursuerStartT > 0 and (now - ST.fastPursuerStartT) or 0

	-- Track relentless pursuer duration (if a stronger snake chases us continuously for >= 6s, hop cleanly out of combat BEFORE they pop 2x speed!)
	if worstGap < 135 and worstClosing > 15 then
		if ST.relentlessChaseStartT == 0 then
			ST.relentlessChaseStartT = now
		end
	else
		ST.relentlessChaseStartT = 0
	end
	local chaseDur = ST.relentlessChaseStartT > 0 and (now - ST.relentlessChaseStartT) or 0

	-- Track how long we have had 0 safe escape rays WHILE physically close (<= hopGap + 35 studs)
	if evadeTag == "EMERGENCY" and safeRays == 0 and worstGap <= (OPT.bailoutHopGap + 35) then
		if ST.emergencyZeroSafeStartT == 0 then
			ST.emergencyZeroSafeStartT = now
		end
	else
		ST.emergencyZeroSafeStartT = 0
	end
	local zeroSafeDur = ST.emergencyZeroSafeStartT > 0 and (now - ST.emergencyZeroSafeStartT) or 0

	-- STAGE 2 (SPLIT-SECOND HARD DISCONNECT FAIL-SAFE — FIRES *BEFORE* TAIL BITE IF TELEPORT IS STILL NEGOTIATING!):
	-- Only fires if OPT.bailoutAllowKick is ON. If we are ALREADY combat-tagged, hold off unless head contact is literally unavoidable (<= 16 studs)!
	if OPT.bailoutAllowKick then
		local imminentReason = nil
		if worstGap <= 10 or (worstGap <= 16 and worstClosing > 8) then
			imminentReason = "contact_gap"
		elseif not alreadyInCombat then
			if worstGap <= OPT.bailoutKickGap and worstClosing > 15 and safeRays <= 1 then
				imminentReason = "kick_gap_trapped"
			elseif realNeck <= 14 and worstGap <= 34 and worstClosing > 10 then
				imminentReason = "real_neck_bite"
			elseif ST.bailoutInProgress and ((realTail <= 18 and worstClosing > 18) or (worstGap <= (OPT.bailoutKickGap + 4) and worstClosing > 15)) then
				imminentReason = "pre_tail_bite_during_hop"
			end
		end

		if imminentReason then
			local valTxt = ST.lastKnownMyExact and F.formatShort(ST.lastKnownMyExact) or ("sz " .. F.round1(myStableSz))
			local detail = ("%s (gap=%.0f, tail=%.0f, spd=%.0f, safe=%d, %s)"):format(
				imminentReason, worstGap, realTail < 900 and realTail or -1, worstSpd, safeRays, valTxt
			)
			if OPT.bailoutDryRun then
				if (now - ST.lastDryRunLogT) >= 1.5 then
					ST.lastDryRunLogT = now
					F.logRoundEvent("bailout_dryrun", { stage = 2, reason = imminentReason, gap = F.round1(worstGap), tailGap = F.round1(realTail), spd = F.round1(worstSpd), safe = safeRays })
					F.N("Bailout DRY-RUN (Stage 2)", "WOULD KICK: " .. detail)
				end
				return false
			end
			F.hardDisconnectNow(detail)
			return true
		end
	end

	if ST.bailoutInProgress then
		-- If teleport has been stuck > 4.5s while killer is still physically dangerous (< 50 studs) and allowed to kick
		if OPT.bailoutAllowKick and (not alreadyInCombat) and (now - ST.bailoutStartedT) > 4.5 and worstGap < 50 then
			F.hardDisconnectNow(("teleport_timeout (gap=%.0f)"):format(worstGap))
		end
		return true
	end

	-- If already combat-tagged, do NOT start a fresh hop (leaving while combat-tagged guarantees snake loss; keep evading until combat expires!)
	if alreadyInCombat then
		return false
	end

	-- STAGE 1 (EARLY PRE-COMBAT SERVER HOP — GIVES ROBLOX 1.5-2.5s TO TELEPORT *BEFORE* TAIL IS TOUCHED!):
	local sustained2xPreCombat = fasterKiller and (fastDur >= 0.25) and (worstGap <= 125 or realTail <= 76)
	local tailPreCombat = (realTail <= OPT.bailoutTailGap and worstClosing > 18 and worstGap <= 125)
		or (realTail <= 32 and worstClosing > 8 and worstGap <= 105)
	local relentlessChaseHop = (chaseDur >= 6.0) and (worstGap <= 130)
	local trappedZeroSafe = (evadeTag == "EMERGENCY")
		and (safeRays == 0)
		and (worstGap <= OPT.bailoutHopGap)
		and (worstClosing > 18)
		and (zeroSafeDur >= 0.20)
	local corneredFatal = (worstGap <= OPT.bailoutKickGap + 14) and (worstClosing > 18) and (safeRays <= 1)

	if sustained2xPreCombat or tailPreCombat or relentlessChaseHop or trappedZeroSafe or corneredFatal then
		local reason = sustained2xPreCombat and "sustained_2x_precombat"
			or (tailPreCombat and "tail_bite_precombat"
			or (relentlessChaseHop and "relentless_pursuer_hop"
			or (trappedZeroSafe and "zero_safe_rays_trapped" or "critical_gap_bailout")))
		if OPT.bailoutDryRun then
			if (now - ST.lastDryRunLogT) >= 1.5 then
				ST.lastDryRunLogT = now
				F.logRoundEvent("bailout_dryrun", { stage = 1, reason = reason, gap = F.round1(worstGap), tailGap = F.round1(realTail), spd = F.round1(worstSpd), safe = safeRays, fDur = F.round2(fastDur), cDur = F.round1(chaseDur) })
				F.N("Bailout DRY-RUN (Stage 1)", ("WOULD HOP: %s (gap=%.0f, tail=%.0f)"):format(reason, worstGap, realTail < 900 and realTail or -1))
			end
			return false
		end
		F.executeServerHopOrDisconnect(reason, false, OPT.bailoutAllowKick)
		return true
	end

	return false
end

-- Smart Server Hunter & Giant-Avoider (runs periodically while calm)
function F.evaluateServerHunter(me, myStableSz, isKingMode, threatHeads, preySnakes)
	if ST.bailoutInProgress or (not OPT.serverHunter and not OPT.hopAwayFromGiants) then
		return
	end
	local now = os.clock()
	if (now - ST.lastHunterEvalT) < 1.5 then
		return
	end
	ST.lastHunterEvalT = now

	local timeInServer = now - ST.serverJoinClock
	local myExact = F.getMyExactValue(me)
	local mySize = myStableSz or me.Size.X

	-- Count strictly bigger giants & high-value edible rivals
	local giantThreat = nil
	for _, th in ipairs(threatHeads) do
		local strictlyBigger
		if myExact and th.exact then
			strictlyBigger = th.exact > myExact * 1.02
		else
			strictlyBigger = th.sz > mySize * 1.12
		end
		if strictlyBigger then
			if not giantThreat or th.gap < giantThreat.gap then
				giantThreat = th
			end
		end
	end

	-- 1. Proactively escape servers with an unkillable bigger giant!
	if giantThreat and (OPT.hopAwayFromGiants or OPT.serverHunter) then
		-- Hop immediately if giant is within 420 studs OR after 5s in server if giant dominates #1
		if giantThreat.gap < 420 or timeInServer >= 5 then
			ST.serverHunterStatus = ("Server: GIANT DETECTED (gap=%d) -> hopping!"):format(math.floor(giantThreat.gap))
			F.executeServerHopOrDisconnect("giant_in_server", true, OPT.emergencyBailout and giantThreat.gap < 180)
			return
		end
	end

	if not OPT.serverHunter then
		ST.serverHunterStatus = giantThreat and "Server: bigger giant present" or ("Server: safe (pool=" .. #C.serverPool .. ")")
		return
	end

	-- Give new servers 10 seconds to finish loading snakes before judging if lobby is empty/dead
	if timeInServer < 10 then
		ST.serverHunterStatus = ("Hunter: scanning server (%.0fs)..."):format(10 - timeInServer)
		return
	end

	-- Check if there are active DiceNormal, Epic+ Small Gifts, or worthwhile edible prey snakes!
	local hasDice = #C.pickupCache.dice > 0
	local hasRareGift = false
	for _, g in ipairs(C.pickupCache.gifts) do
		if (g.rarity or 0) >= 6 then
			hasRareGift = true
			break
		end
	end

	local juicyRivals = 0
	local totalPrey = 0
	if preySnakes then
		for _, sn in ipairs(preySnakes) do
			if sn.fullPrey then
				totalPrey = totalPrey + 1
				local juicy = false
				if myExact and sn.headExact then
					-- Any rival within 1/1000 of our score (or >= 1T when we're smaller) is worth hunting!
					juicy = (sn.headExact >= myExact / 1024) or (sn.headSize >= mySize * 0.65)
				else
					juicy = (sn.headSize >= mySize * 0.60)
				end
				if juicy then
					juicyRivals = juicyRivals + 1
				end
			end
		end
	end

	if hasDice or hasRareGift or juicyRivals > 0 then
		ST.lastHunterActionT = now
		ST.serverHunterStatus = ("Hunter: STAYING (%d juicy rivals, %d dice, pool=%d)"):format(
			juicyRivals, #C.pickupCache.dice, #C.serverPool
		)
		return
	end

	local dryTime = now - ST.lastHunterActionT
	if dryTime >= OPT.hunterDrySec then
		ST.serverHunterStatus = ("Hunter: lobby dry (%d prey) -> hopping to busy server!"):format(totalPrey)
		F.executeServerHopOrDisconnect("hunter_find_targets", true, false)
	else
		ST.serverHunterStatus = ("Hunter: lobby quiet (hop in %.0fs | pool=%d)"):format(
			math.max(0, OPT.hunterDrySec - dryTime), #C.serverPool
		)
	end
end


-- =========================================================

-- =========================================================
-- AUTO REWARDS, GEM UPGRADES, PERK CARD PICKER & SMART DASH (v21.0)
-- Strictly Robux-safe: NEVER clicks any button containing Robux prices/icons/keywords!
-- =========================================================
local ROBUX_BLOCK_WORDS = {
	"robux", "r$", "+1 spin", "+10 spin", "+5 level", "+15 level", "+50 level",
	"2x speed", "double", "re-roll", "reroll", "revive", "gamepass", "vip",
	"buy ", "purchase", "skip", "199", "999", "499", "299", "69",
}

function F.fireGuiButton(btn, tryAllSignals)
	if not btn or not btn.Parent then
		return false
	end
	local fired = false
	if type(getconnections) == "function" then
		local sigs = tryAllSignals and { "Activated", "MouseButton1Click", "MouseButton1Down", "MouseButton1Up" }
			or { "Activated", "MouseButton1Click", "MouseButton1Down" }
		for _, sigName in ipairs(sigs) do
			local okSig, sig = pcall(function() return btn[sigName] end)
			if okSig and sig then
				local okC, conns = pcall(getconnections, sig)
				if okC and type(conns) == "table" and #conns > 0 then
					for _, conn in ipairs(conns) do
						pcall(function() conn:Fire() end)
						fired = true
					end
					if fired and not tryAllSignals then
						break
					end
				end
			end
		end
	end
	if (not fired or tryAllSignals) and type(firesignal) == "function" then
		for _, sigName in ipairs({ "Activated", "MouseButton1Click" }) do
			local okSig, sig = pcall(function() return btn[sigName] end)
			if okSig and sig then
				if pcall(firesignal, sig) then
					fired = true
					if not tryAllSignals then
						break
					end
				end
			end
		end
	end
	return fired
end

-- Checks if `desc` is visible all the way up to `stopAt` (ignores hidden child frames like DoneFrame.Visible = false!)
function F.isVisibleWithin(desc, stopAt)
	local cur = desc
	local depth = 0
	while cur and cur ~= stopAt and depth < 14 do
		depth = depth + 1
		if cur:IsA("GuiObject") then
			if not cur.Visible then
				return false
			end
		elseif cur:IsA("LayerCollector") then
			if not cur.Enabled then
				return false
			end
			break
		end
		cur = cur.Parent
	end
	return true
end

function F.collectGuiTextLower(inst)
	if not inst then
		return "", ""
	end
	local parts = {}
	if inst:IsA("TextButton") or inst:IsA("TextLabel") then
		if type(inst.Text) == "string" and inst.Text ~= "" then
			parts[#parts + 1] = inst.Text:gsub("<[^>]+>", " ")
		end
	end
	for _, d in ipairs(inst:GetDescendants()) do
		if (d:IsA("TextLabel") or d:IsA("TextButton")) and d.Visible and F.isVisibleWithin(d, inst) then
			if type(d.Text) == "string" and d.Text ~= "" then
				parts[#parts + 1] = d.Text:gsub("<[^>]+>", " ")
			end
		end
	end
	local raw = table.concat(parts, " | "):gsub("%s+", " "):match("^%s*(.-)%s*$") or ""
	return raw, raw:lower()
end

function F.hasRobuxIndicator(inst, textLower)
	local nLow = (inst and inst.Name or ""):lower()
	if nLow:find("robux") or nLow:find("product") or nLow:find("pass") or nLow:find("shop") or nLow:find("buy") then
		return true
	end
	if textLower and textLower ~= "" then
		if F.strMatchesAny(textLower, ROBUX_BLOCK_WORDS) then
			return true
		end
	end
	if inst then
		for _, d in ipairs(inst:GetDescendants()) do
			local dn = d.Name:lower()
			if dn:find("robux") or dn:find("devproduct") or dn:find("gamepass") then
				if not d:IsA("GuiObject") or (d.Visible and F.isVisibleWithin(d, inst)) then
					return true
				end
			end
		end
	end
	return false
end

-- Auto-minimizes the Skyline Network script menu so Overnight AFK never leaves the menu blocking the center of the screen!
function F.minimizeScriptMenu()
	local minimized = false
	pcall(function()
		local roots = {}
		if type(gethui) == "function" then
			local okH, h = pcall(gethui)
			if okH and h then roots[#roots + 1] = h end
		end
		local okCG, cg = pcall(function() return game:GetService("CoreGui") end)
		if okCG and cg then roots[#roots + 1] = cg end
		local pg = LP:FindFirstChild("PlayerGui")
		if pg then roots[#roots + 1] = pg end

		for _, root in ipairs(roots) do
			for _, gui in ipairs(root:GetChildren()) do
				if gui:IsA("ScreenGui") and gui.Enabled then
					local hasOurTitle = false
					local ourWindowFrame = nil
					for _, d in ipairs(gui:GetDescendants()) do
						if d:IsA("TextLabel") and d.Visible and type(d.Text) == "string" then
							local t = d.Text
							if t:find("Custom Build v") or t:find("Smart auto play") then
								hasOurTitle = true
								local p = d.Parent
								while p and p.Parent and p.Parent ~= gui do
									p = p.Parent
								end
								if p and p:IsA("GuiObject") then
									ourWindowFrame = p
								end
								break
							end
						end
					end
					if hasOurTitle then
						local searchRoot = ourWindowFrame or gui
						-- Look for the "-" minimize button in the Skyline Network titlebar!
						local minBtn = nil
						for _, b in ipairs(searchRoot:GetDescendants()) do
							if b:IsA("GuiButton") and F.isGuiTrulyVisible(b) and b.AbsoluteSize.X <= 48 and b.AbsoluteSize.Y <= 48 then
								local raw, low = F.collectGuiTextLower(b)
								local bn = b.Name:lower()
								if raw == "-" or raw == "–" or raw == "—" or raw == "_" or bn:find("min") then
									minBtn = b
									break
								end
							end
						end
						if minBtn then
							F.fireGuiButton(minBtn, false)
							minimized = true
							return
						end
					end
				end
			end
		end
	end)
	return minimized
end

-- 1. PLAYTIME GIFTS (Claims ONLY unlocked unclaimed Playtime milestones + 1h Big Prize; never spams already-opened daily gifts!)
function F.hasAlreadyOpenedToast()
	local found = false
	pcall(function()
		for _, d in ipairs(MS:GetDescendants()) do
			if d:IsA("TextLabel") and d.Visible and F.isGuiTrulyVisible(d) then
				local low = (d.Text or ""):lower()
				if low:find("already opened") or low:find("already claimed") then
					found = true
					break
				end
			end
		end
	end)
	return found
end

function F.claimGifts()
	local ps = MS:FindFirstChild("PlaytimeScreen")
	if not ps then
		return 0
	end
	local now = os.clock()
	local claimed = 0
	local fired = {}

	local function tryClaimButton(b, container)
		if not b or fired[b] or not b:IsA("GuiButton") then
			return
		end
		local blExp = C.giftBtnBlacklist[b]
		if blExp and now < blExp then
			return
		end
		-- Ignore hidden buttons or buttons whose parent inside PlaytimeScreen is hidden!
		if (not b.Visible) or (not F.isVisibleWithin(b, ps)) then
			return
		end
		if container then
			local lock = container:FindFirstChild("Lock")
			local check = container:FindFirstChild("Check")
			local done = container:FindFirstChild("Done") or container:FindFirstChild("Claimed")
			if (lock and lock.Visible) or (check and check.Visible) or (done and done.Visible) then
				return
			end
			local _, cTxt = F.collectGuiTextLower(container)
			if cTxt:find("claimed") or cTxt:find("opened") or cTxt:find("locked") or cTxt:find("done") or cTxt:find("tomorrow") or cTxt:match("%d+:%d+") then
				return
			end
		end
		local _, txtLow = F.collectGuiTextLower(b)
		if txtLow:find("claimed") or txtLow:find("opened") or txtLow:find("locked") or txtLow:find("done") or txtLow:find("tomorrow") or F.hasRobuxIndicator(b, txtLow) then
			return
		end
		if txtLow == "" or txtLow:find("claim") or b.Name:lower():find("claim") then
			fired[b] = true
			if F.fireGuiButton(b, false) then
				task.wait(0.28)
				if F.hasAlreadyOpenedToast() then
					C.giftBtnBlacklist[b] = os.clock() + 3600
				else
					claimed = claimed + 1
				end
			end
		end
	end

	-- Standard milestone grid
	pcall(function()
		local gifts = ps.Window.Content.Gifts
		for _, gift in ipairs(gifts:GetChildren()) do
			local b = gift:FindFirstChild("ClaimButton") or gift:FindFirstChild("Claim")
			if b then
				tryClaimButton(b, gift)
			end
		end
	end)

	-- Also catch the 1h Big Prize Claim button (sibling of Gifts inside PlaytimeScreen)
	pcall(function()
		for _, d in ipairs(ps:GetDescendants()) do
			if d:IsA("GuiButton") and not fired[d] then
				local dn = d.Name:lower()
				if dn:find("claim") then
					tryClaimButton(d, d.Parent)
				end
			end
		end
	end)

	return claimed
end

-- 1B. AUTO-CLAIM QUESTS (Daily / Weekly / Achievements + Completion Rewards — Reliably claims ALL & ALWAYS closes!)
function F.findQuestsHudButton()
	local bestBtn, badgeCount = nil, 0
	pcall(function()
		for _, d in ipairs(MS:GetDescendants()) do
			if d:IsA("GuiButton") and F.isGuiTrulyVisible(d) then
				local dn = d.Name:lower()
				local _, low = F.collectGuiTextLower(d)
				if dn:find("quest") or low == "quests" or low:find("^quests") or low:find("quests%s*|%s*%d+") then
					-- Exclude buttons inside the Quests modal itself (only match left-side HUD button!)
					local inModal = false
					local anc = d.Parent
					while anc and anc ~= MS do
						if anc.Name:lower():find("quest") and anc.Parent == MS then
							inModal = true
							break
						end
						anc = anc.Parent
					end
					if not inModal then
						local cnt = 0
						local badge = d:FindFirstChild("Badge")
						if badge and F.isGuiTrulyVisible(badge) then
							local cLbl = badge:FindFirstChild("Count") or badge:FindFirstChildWhichIsA("TextLabel")
							if cLbl and F.isGuiTrulyVisible(cLbl) then
								cnt = tonumber((cLbl.Text or ""):match("^%s*(%d+)%s*$")) or 0
							end
						else
							for _, sub in ipairs(d:GetDescendants()) do
								if sub:IsA("TextLabel") and F.isGuiTrulyVisible(sub) then
									local n = tonumber((sub.Text or ""):match("^%s*(%d+)%s*$"))
									if n and n > cnt and n <= 50 then
										cnt = n
									end
								end
							end
						end
						bestBtn = d
						badgeCount = cnt
						break
					end
				end
			end
		end
	end)
	return bestBtn, badgeCount
end

function F.findQuestsScreen()
	for _, ch in ipairs(MS:GetChildren()) do
		if ch.Name:lower():find("quest") then
			return ch
		end
	end
	for _, d in ipairs(MS:GetDescendants()) do
		if d:IsA("TextLabel") and type(d.Text) == "string" then
			local low = d.Text:lower()
			if low == "daily quests" or low == "weekly quests" or low == "daily completion reward" then
				local p = d.Parent
				while p and p.Parent and p.Parent ~= MS do
					p = p.Parent
				end
				if p then
					return p
				end
			end
		end
	end
	return nil
end

-- Checks whether the Quests panel is ACTUALLY open on screen (not just a wrapper ScreenGui/Frame with Visible=true!)
function F.isQuestsWindowOpen(qs)
	if not qs or not qs.Parent then
		return false
	end
	local open = false
	pcall(function()
		local vp = Cam and Cam.ViewportSize or Vector2.new(1280, 720)
		for _, d in ipairs(qs:GetDescendants()) do
			if d:IsA("TextLabel") and d.Visible and F.isGuiTrulyVisible(d) then
				local low = (d.Text or ""):lower()
				if low == "quests" or low == "daily quests" or low == "weekly quests" or low == "achievements" then
					local pos = d.AbsolutePosition
					local sz = d.AbsoluteSize
					if sz.X > 10 and sz.Y > 8 and pos.X >= -20 and pos.X < vp.X + 20 and pos.Y >= -20 and pos.Y < vp.Y + 20 then
						open = true
						break
					end
				end
			end
		end
	end)
	return open
end

function F.closeQuestsWindow(qs, hudBtn)
	if not F.isQuestsWindowOpen(qs) then
		return true
	end

	-- 1. Try explicit Close / X button by name or text
	local closeBtn = nil
	local fallbackTopRightBtn = nil
	local bestCornerScore = -1e9
	pcall(function()
		for _, d in ipairs(qs:GetDescendants()) do
			if d:IsA("GuiButton") and F.isGuiTrulyVisible(d) then
				local dn = d.Name:lower()
				local raw, low = F.collectGuiTextLower(d)
				if dn:find("close") or dn:find("exit") or dn == "x" or low == "x" or raw == "×" or raw == "✕" or low == "close" then
					closeBtn = d
					break
				end
				-- Track small top-right square button (red X ImageButton with no text!)
				local sz = d.AbsoluteSize
				if sz.X >= 18 and sz.X <= 82 and sz.Y >= 18 and sz.Y <= 82 and not low:find("claim") and not low:find("daily") and not low:find("weekly") and not low:find("achievement") then
					local sc = d.AbsolutePosition.X - d.AbsolutePosition.Y * 1.4
					if sc > bestCornerScore then
						bestCornerScore = sc
						fallbackTopRightBtn = d
					end
				end
			end
		end
	end)

	local targetClose = closeBtn or fallbackTopRightBtn
	if targetClose then
		F.fireGuiButton(targetClose, false)
		task.wait(0.18)
		if not F.isQuestsWindowOpen(qs) then
			return true
		end
		-- Retry with all signals (in case Close is bound to MouseButton1Click instead of Activated)
		F.fireGuiButton(targetClose, true)
		task.wait(0.18)
		if not F.isQuestsWindowOpen(qs) then
			return true
		end
	end

	-- 2. Fallback: toggle via left-side HUD Quests button
	if hudBtn and hudBtn.Parent then
		F.fireGuiButton(hudBtn, false)
		task.wait(0.18)
	end
	return not F.isQuestsWindowOpen(qs)
end

-- Helper: checks if a Claim button is still showing "Claim" (and not flipped to "Done")
function F.isClaimButtonStillActive(btn, labelRef)
	if not btn or not btn.Parent or not F.isGuiTrulyVisible(btn) then
		return false
	end
	if labelRef and (not labelRef.Parent or not F.isGuiTrulyVisible(labelRef)) then
		return false
	end
	local _, low = F.collectGuiTextLower(btn)
	if labelRef and low == "" then
		low = (labelRef.Text or ""):lower()
	end
	if low:find("done") or low:find("claimed") then
		return false
	end
	return low:find("claim") ~= nil or btn.Name:lower():find("claim") ~= nil
end

-- Finds & clicks EVERY green "Claim" button on the currently open Quests tab (handles TextButtons, ImageButtons, and sibling-label overlays!)
function F.claimVisibleQuestButtonsIn(root)
	if not root then
		return 0
	end
	local claimed = 0
	local fired = {}

	for pass = 1, 3 do
		local candidates = {}
		pcall(function()
			-- Method 1: Direct GuiButtons whose visible text/name says "Claim"
			for _, d in ipairs(root:GetDescendants()) do
				if d:IsA("GuiButton") and not fired[d] and F.isGuiTrulyVisible(d) then
					local _, low = F.collectGuiTextLower(d)
					local dn = d.Name:lower()
					local isClaimText = (low == "claim") or (low:find("^claim%s*$") ~= nil) or (low:find("claim") and not low:find("claimed"))
					local isDone = low:find("done") or low:find("claimed") or low:find("locked") or low:find("progress")
					local isTab = low:find("daily") or low:find("weekly") or low:find("achievement")
					if (isClaimText or dn:find("claim")) and (not isDone) and (not isTab) and (not F.hasRobuxIndicator(d, low)) then
						candidates[#candidates + 1] = { btn = d, lbl = nil }
					end
				end
			end

			-- Method 2: Visible "Claim" TextLabels whose clickable GuiButton is a parent OR sibling overlay!
			local seenBtn = {}
			for _, c in ipairs(candidates) do seenBtn[c.btn] = true end
			for _, d in ipairs(root:GetDescendants()) do
				if d:IsA("TextLabel") and d.Visible and F.isGuiTrulyVisible(d) then
					local low = (d.Text or ""):gsub("<[^>]+>", ""):match("^%s*(.-)%s*$"):lower()
					if low == "claim" then
						local btn = d:FindFirstAncestorWhichIsA("GuiButton")
						if not btn and d.Parent then
							btn = d.Parent:FindFirstChildWhichIsA("GuiButton")
							if not btn and d.Parent.Parent then
								btn = d.Parent.Parent:FindFirstChildWhichIsA("GuiButton")
							end
						end
						if btn and not fired[btn] and not seenBtn[btn] and F.isGuiTrulyVisible(btn) and not F.hasRobuxIndicator(btn, low) then
							seenBtn[btn] = true
							candidates[#candidates + 1] = { btn = btn, lbl = d }
						end
					end
				end
			end
		end)

		local passHits = 0
		for _, item in ipairs(candidates) do
			local btn = item.btn
			if not fired[btn] and F.isClaimButtonStillActive(btn, item.lbl) then
				fired[btn] = true
				-- First try standard single-signal fire, then escalate to all signals ONLY if still showing "Claim"!
				F.fireGuiButton(btn, false)
				task.wait(0.18)
				if F.isClaimButtonStillActive(btn, item.lbl) then
					F.fireGuiButton(btn, true)
					task.wait(0.22)
				end
				if not F.isClaimButtonStillActive(btn, item.lbl) then
					claimed = claimed + 1
					passHits = passHits + 1
					ST.questsClaimedCount = ST.questsClaimedCount + 1
				end
			end
		end

		if passHits == 0 then
			break
		end
		task.wait(0.24) -- Wait for Daily/Weekly Completion Reward to flip to green "Claim"!
	end

	return claimed
end

function F.claimQuests(forceOpen)
	if ST.questClaimBusy or ST.perkPickerBusy then
		return 0
	end
	if (not forceOpen) and ST.isFleeingState then
		return 0
	end
	local now = os.clock()
	if (not forceOpen) and now < ST.questBackoffUntil then
		return 0
	end

	ST.questClaimBusy = true
	local totalClaimed = 0

	local qs = F.findQuestsScreen()
	local hudBtn, badgeCount = F.findQuestsHudButton()
	local wasOpen = F.isQuestsWindowOpen(qs)

	-- Only open Quests when there's actually a red badge > 0 (or manual button tapped) — or if already open!
	if (badgeCount > 0 or forceOpen or wasOpen) and (not ST.isFleeingState or forceOpen) then
		if not wasOpen and hudBtn then
			F.fireGuiButton(hudBtn, false)
			task.wait(0.32)
			qs = F.findQuestsScreen()
		end

		if qs and F.isQuestsWindowOpen(qs) then
			-- Claim immediately on current tab
			totalClaimed = totalClaimed + F.claimVisibleQuestButtonsIn(qs)

			-- Gather Daily, Weekly, Achievements tabs in deterministic order (Daily first!)
			local tabOrder = {}
			pcall(function()
				for _, d in ipairs(qs:GetDescendants()) do
					if d:IsA("GuiButton") and F.isGuiTrulyVisible(d) then
						local _, low = F.collectGuiTextLower(d)
						if not low:find("completion") and not low:find("claim") and not F.hasRobuxIndicator(d, low) then
							local pri = low:find("daily") and 1 or (low:find("weekly") and 2 or (low:find("achievement") and 3 or nil))
							if pri then
								tabOrder[#tabOrder + 1] = { pri = pri, btn = d }
							end
						end
					end
				end
			end)
			table.sort(tabOrder, function(a, b) return a.pri < b.pri end)

			for _, tb in ipairs(tabOrder) do
				if ST.isFleeingState and not forceOpen then
					break
				end
				F.fireGuiButton(tb.btn, false)
				task.wait(0.26)
				totalClaimed = totalClaimed + F.claimVisibleQuestButtonsIn(qs)
			end

			-- ALWAYS close Quests cleanly if we opened it (never leave Achievements stuck over the screen!)
			if not wasOpen then
				F.closeQuestsWindow(qs, hudBtn)
			end
		end

		-- If badge was > 0 and nothing could be claimed, back off 45s so we never spam-flash the Quests panel!
		if (not forceOpen) and badgeCount > 0 and totalClaimed == 0 then
			ST.questBackoffUntil = os.clock() + 45
		end
	end

	if totalClaimed > 0 then
		ST.questBackoffUntil = 0
		F.logRoundEvent("quests_claimed", { count = totalClaimed })
		F.N("Quests", ("Auto-claimed %d quest reward%s!"):format(totalClaimed, totalClaimed == 1 and "" or "s"))
	end
	ST.questClaimBusy = false
	return totalClaimed
end

-- =========================================================
-- OVERNIGHT AFK: ROBUX-SAFE POPUP DISMISSER & AUTO-WALK TO PLAY PORTAL (v24.0)
-- Handles "You left in combat" [Close], death screen [Play Again], and walking into the Play (Up to 60) portal!
-- =========================================================
function F.dismissBlockingLobbyPopups()
	local now = os.clock()
	if (now - ST.lastPopupDismissT) < 0.85 then
		return false
	end
	local clicked = false
	pcall(function()
		-- Look for blocking modal alerts like "You left in combat", "Your ... snake was lost", "cut your head", etc.
		local hasBlockingModal = false
		for _, d in ipairs(MS:GetDescendants()) do
			if d:IsA("TextLabel") and d.Visible and F.isGuiTrulyVisible(d) then
				local low = (d.Text or ""):lower()
				if low:find("left in combat") or low:find("snake was lost") or low:find("cut your head") or low:find("you died") or low:find("get it back") then
					hasBlockingModal = true
					break
				end
			end
		end
		if not hasBlockingModal then
			return
		end

		-- Click ONLY the safe blue "Close" / "Play Again" / "Lobby" / "Continue" button (STRICTLY NEVER Revive / Robux!)
		for _, d in ipairs(MS:GetDescendants()) do
			if d:IsA("GuiButton") and F.isGuiTrulyVisible(d) and d.AbsoluteSize.X >= 50 and d.AbsoluteSize.Y >= 24 then
				local _, low = F.collectGuiTextLower(d)
				local dn = d.Name:lower()
				if not F.hasRobuxIndicator(d, low) and not low:find("revive") and not low:find("2x") and not low:find("double") then
					if low == "close" or low == "play again" or low == "respawn" or low == "continue" or low == "ok" or dn == "closebutton" then
						ST.lastPopupDismissT = now
						if F.fireGuiButton(d) then
							clicked = true
							F.logUserAction("auto_dismiss_popup", { button = low ~= "" and low or d.Name })
							F.N("AFK Auto-Resume", "Dismissed popup (" .. (low ~= "" and low or d.Name) .. ")")
							break
						end
					end
				end
			end
		end
	end)
	return clicked
end

function F.getLobbyActor()
	-- 1. Check CameraSubject first (in Merge.io's lobby, CameraSubject is the player's lobby cube or Character Humanoid!)
	local subj = Cam and Cam.CameraSubject or nil
	local char = LP.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid") or nil
	local hrp = char and (char:FindFirstChild("HumanoidRootPart") or char.PrimaryPart) or nil

	if subj and subj:IsA("BasePart") and subj.Parent then
		return subj, subj.Position, hum
	end
	if subj and subj:IsA("Humanoid") then
		local root = subj.RootPart or hrp
		if root then
			return root, root.Position, subj
		end
	end
	if hrp then
		return hrp, hrp.Position, hum
	end
	if type(genv.MERGE_STATE) == "table" and type(genv.MERGE_STATE.x) == "number" and type(genv.MERGE_STATE.z) == "number" then
		return nil, Vector3.new(genv.MERGE_STATE.x, 0, genv.MERGE_STATE.z), hum
	end
	return nil, nil, hum
end

local PORTAL_EXCLUDE_WORDS = {
	"grinch", "boss", "event", "skin", "shop", "store", "upgrade", "gift",
	"vip", "robux", "wheel", "spin", "fountain", "leaderboard", "top ", "coming soon",
}

function F.findPlayPortalTarget(actorPos)
	local now = os.clock()
	if ST.lobbyPortalCache.pos and (now - ST.lobbyPortalCache.t) < 1.2 then
		if (not ST.lobbyPortalCache.part) or ST.lobbyPortalCache.part.Parent then
			return ST.lobbyPortalCache.pos, ST.lobbyPortalCache.part, ST.lobbyPortalCache.label
		end
	end
	ST.lobbyPortalCache.t = now

	local bestPos, bestPart, bestLabel, bestScore = nil, nil, nil, -1e9
	local myY = actorPos and actorPos.Y or 0

	pcall(function()
		-- 1. Primary: Look for the "Play" / "Up to 60" sign above the main Play portal (strictly excluding Grinch Boss!)
		for _, desc in ipairs(workspace:GetDescendants()) do
			if desc:IsA("BillboardGui") or desc:IsA("SurfaceGui") then
				if desc.Enabled ~= false then
					local raw, low = F.collectGuiTextLower(desc)
					if low ~= "" and not F.strMatchesAny(low, PORTAL_EXCLUDE_WORDS) then
						local isUpTo = low:find("up to %d+") ~= nil
						local isPlaySign = (low == "play") or (low:find("^play%s*|") ~= nil) or (low:find("|%s*play$") ~= nil) or (low:find("play") and isUpTo)
						if isUpTo or isPlaySign then
							local adornee = desc.Adornee
							local host = (adornee and adornee:IsA("BasePart")) and adornee or desc:FindFirstAncestorWhichIsA("BasePart")
							local hostModel = host and host:FindFirstAncestorWhichIsA("Model") or desc:FindFirstAncestorWhichIsA("Model")
							local hostNameLow = ((host and host.Name or "") .. " " .. (hostModel and hostModel.Name or "")):lower()
							if host and not F.strMatchesAny(hostNameLow, PORTAL_EXCLUDE_WORDS) then
								-- Also check sibling labels in the same model so "Grinch Boss" / "PLAY" is 100% excluded!
								local modelTxtLow = ""
								if hostModel and hostModel ~= workspace then
									_, modelTxtLow = F.collectGuiTextLower(hostModel)
								end
								if not F.strMatchesAny(modelTxtLow, PORTAL_EXCLUDE_WORDS) then
									local hp = host.Position
									local d = actorPos and F.flat(hp - actorPos).Magnitude or 0
									if d < 320 and (not actorPos or math.abs(hp.Y - myY) < 60) then
										local sc = (isUpTo and 300 or 180) - d * 0.5
										if sc > bestScore then
											bestScore = sc
											bestPos = hp
											bestPart = host
											bestLabel = raw:sub(1, 32)
										end
									end
								end
							end
						end
					end
				end
			end
		end

		-- 2. Fallback: Named PlayPortal / ArenaPortal / MainPortal model or part
		if not bestPos then
			for _, obj in ipairs(workspace:GetDescendants()) do
				if obj:IsA("BasePart") or obj:IsA("Model") then
					local nLow = obj.Name:lower()
					if (nLow:find("playportal") or nLow:find("arenaportal") or nLow:find("mainportal") or nLow == "play" or (nLow:find("portal") and not F.strMatchesAny(nLow, PORTAL_EXCLUDE_WORDS))) then
						local p, part = nil, nil
						if obj:IsA("BasePart") then
							p, part = obj.Position, obj
						else
							part = obj.PrimaryPart or obj:FindFirstChildWhichIsA("BasePart", true)
							p = part and part.Position or nil
						end
						if p and actorPos then
							local d = F.flat(p - actorPos).Magnitude
							if d > 4 and d < 280 and math.abs(p.Y - myY) < 40 then
								local sc = 110 - d * 0.5
								if sc > bestScore then
									bestScore = sc
									bestPos = p
									bestPart = part
									bestLabel = obj.Name
								end
							end
						end
					end
				end
			end
		end

		-- 3. Refine aim point to the portal's floor pad / arch center directly below the floating "Play" sign!
		if bestPos and bestPart then
			local model = bestPart:FindFirstAncestorWhichIsA("Model")
			if model and model ~= workspace then
				local bestPad, bestPadD = nil, 1e9
				for _, p in ipairs(model:GetDescendants()) do
					if p:IsA("BasePart") then
						local horiz = math.sqrt((p.Position.X - bestPos.X) ^ 2 + (p.Position.Z - bestPos.Z) ^ 2)
						local dy = actorPos and math.abs(p.Position.Y - myY) or 0
						if horiz <= 22 and dy < 16 and (p.CanTouch or p.Name:lower():find("pad") or p.Name:lower():find("touch") or p.Name:lower():find("enter") or p.Name:lower():find("portal")) then
							if dy < bestPadD then
								bestPadD = dy
								bestPad = p
							end
						end
					end
				end
				if bestPad then
					bestPart = bestPad
					bestPos = bestPad.Position
				end
			end
		end
	end)

	ST.lobbyPortalCache.pos = bestPos
	ST.lobbyPortalCache.part = bestPart
	ST.lobbyPortalCache.label = bestLabel
	return bestPos, bestPart, bestLabel
end

function F.stepLobbyAutoEnter()
	if not OPT.autoEnterPortal or not OPT.godFarm then
		if ST.steerLock then
			ST.steerLock = false
			pcall(Ctl.force, nil)
		end
		ST.lobbyStatus = "Lobby: waiting (auto-portal OFF)"
		ST.lobbyNearPortalSince = 0
		return
	end

	-- 1. Dismiss any blocking non-Robux popup first (e.g., "You left in combat" -> Close)
	if F.dismissBlockingLobbyPopups() then
		ST.lobbyStatus = "Lobby: dismissed popup"
		return
	end

	-- 2. Locate our lobby cube/character & the main Play (Up to 60) portal
	local actorPart, actorPos, hum = F.getLobbyActor()
	if not actorPos then
		ST.lobbyStatus = "Lobby: waiting for spawn..."
		return
	end

	local portalPos, portalPart, portalLbl = F.findPlayPortalTarget(actorPos)
	if not portalPos then
		ST.lobbyStatus = "Lobby: scanning for Play portal..."
		ST.lobbyNearPortalSince = 0
		return
	end

	local dx, dz = portalPos.X - actorPos.X, portalPos.Z - actorPos.Z
	local dist = math.sqrt(dx * dx + dz * dz)
	local now = os.clock()

	-- Aim slightly *through* the portal arch (+6 studs past center) so we never stop 1 stud short of the touch trigger!
	local ux, uz
	if dist > 0.5 then
		ux, uz = dx / dist, dz / dist
	else
		ux, uz = 0, -1
	end

	-- Gentle sway if we've been right at the portal for > 2.5s without triggering yet
	if dist <= 18 then
		if ST.lobbyNearPortalSince == 0 then
			ST.lobbyNearPortalSince = now
		end
		local stuckSec = now - ST.lobbyNearPortalSince
		if stuckSec > 2.2 then
			local sway = math.sin(now * 4.5) * 0.65
			local sx = ux - uz * sway
			local sz = uz + ux * sway
			local sm = math.sqrt(sx * sx + sz * sz)
			if sm > 0.01 then
				ux, uz = sx / sm, sz / sm
			end
		end
		-- Optional touch trigger assist if standing right inside portal > 3.5s
		if stuckSec > 3.5 and actorPart and portalPart and type(firetouchinterest) == "function" then
			pcall(firetouchinterest, actorPart, portalPart, 0)
			pcall(firetouchinterest, actorPart, portalPart, 1)
		end
	else
		ST.lobbyNearPortalSince = 0
	end

	local dir = Vector3.new(ux, 0, uz)
	local goalPos = Vector3.new(portalPos.X + ux * 6, actorPos.Y, portalPos.Z + uz * 6)

	-- Drive via BOTH ControlsController AND Humanoid so it works seamlessly with Merge.io's lobby controller!
	ST.steerLock = true
	pcall(Ctl.force, dir)
	if hum and hum.Parent then
		pcall(function()
			hum:MoveTo(goalPos)
		end)
	end

	ST.lobbyStatus = ("Lobby -> Play Portal [%s] (d=%d)"):format(tostring(portalLbl or "Play"), math.floor(dist))
	ST.targetDebugText = ST.lobbyStatus
end

-- 2. FREE WHEEL AUTO-SPINNER (Strictly checks free spins > 0 & avoids +1/+10 Robux Spin buttons!)
function F.findWheelScreen()
	for _, ch in ipairs(MS:GetChildren()) do
		local nLow = ch.Name:lower()
		if nLow:find("wheel") or nLow:find("spin") then
			return ch
		end
	end
	for _, d in ipairs(MS:GetDescendants()) do
		if d:IsA("TextLabel") and type(d.Text) == "string" and d.Text:lower() == "chances" then
			local p = d.Parent
			while p and p.Parent and p.Parent ~= MS do
				p = p.Parent
			end
			if p then
				return p
			end
		end
	end
	return nil
end

function F.getFreeWheelSpins()
	local spins = 0
	pcall(function()
		-- Check top-right HUD wheel icon badge first
		local top = MS:FindFirstChild("HudScreen") and MS.HudScreen:FindFirstChild("Top")
		if top then
			for _, ch in ipairs(top:GetChildren()) do
				local nLow = ch.Name:lower()
				if nLow:find("wheel") or nLow:find("spin") then
					local badge = ch:FindFirstChild("Badge")
					local cnt = badge and badge:FindFirstChild("Count")
					if cnt and cnt:IsA("TextLabel") and F.isGuiTrulyVisible(cnt) then
						local n = tonumber((cnt.Text or ""):match("%d+"))
						if n and n > spins then
							spins = n
						end
					end
				end
			end
		end

		-- Also check inside WheelScreen ("2 spins" / "1 spin")
		local ws = F.findWheelScreen()
		if ws then
			for _, d in ipairs(ws:GetDescendants()) do
				if d:IsA("TextLabel") and type(d.Text) == "string" then
					local low = d.Text:lower()
					if not low:find("%+") and not low:find("free spin in") then
						local n = tonumber(low:match("^(%d+)%s*spins?$"))
						if n and n > spins then
							spins = n
						end
					end
				end
			end
		end
	end)
	return spins
end

function F.spinFreeWheelOnce()
	local spins = F.getFreeWheelSpins()
	if spins <= 0 then
		return false
	end
	local ws = F.findWheelScreen()
	if not ws then
		return false
	end

	local spinBtn = nil
	pcall(function()
		for _, d in ipairs(ws:GetDescendants()) do
			if d:IsA("GuiButton") then
				local _, txtLow = F.collectGuiTextLower(d)
				local dn = d.Name:lower()
				local isPaid = txtLow:find("%+") or txtLow:find("10") or txtLow:find("25") or txtLow:find("199")
					or dn:find("buy") or dn:find("plus") or dn:find("robux") or dn:find("pack")
					or F.hasRobuxIndicator(d, txtLow)
				if not isPaid then
					if txtLow == "spin!" or txtLow == "spin" or (dn:find("spin") and not dn:find("close")) then
						spinBtn = d
						break
					end
				end
			end
		end
	end)

	if spinBtn and F.fireGuiButton(spinBtn) then
		ST.wheelSpinsUsed = ST.wheelSpinsUsed + 1
		F.logRoundEvent("wheel_spun", { spinsBefore = spins })
		return true
	end
	return false
end

-- 3. ROBUX-SAFE GEM / DIAMOND ABILITY UPGRADER
local GEM_STAT_KEYWORDS = {
	"speed", "boost tank", "boost recharge", "magnet", "agility", "cooldown", "turbo", "dash",
}

function F.upgradeAbilitiesWithGems()
	local bought = 0
	pcall(function()
		for _, screen in ipairs(MS:GetChildren()) do
			local sn = screen.Name:lower()
			if (sn:find("upgrade") or sn:find("stat") or sn:find("shop") or sn:find("store") or sn:find("ability"))
				and not (sn:find("playtime") or sn:find("wheel") or sn:find("skin") or sn:find("robux") or sn:find("pass"))
			then
				for _, btn in ipairs(screen:GetDescendants()) do
					if btn:IsA("GuiButton") then
						local bn = btn.Name:lower()
						local _, btnTxt = F.collectGuiTextLower(btn)
						local par = btn.Parent
						local _, parTxt = par and F.collectGuiTextLower(par) or "", ""
						local combined = bn .. " " .. btnTxt .. " " .. parTxt

						-- Must explicitly match a stat/ability name AND show a Gem/Diamond indicator, and NEVER Robux!
						local matchesStat = F.strMatchesAny(combined, GEM_STAT_KEYWORDS)
						local isGemCost = combined:find("gem") or combined:find("diamond")
						if not isGemCost then
							for _, d in ipairs(btn:GetDescendants()) do
								local dn = d.Name:lower()
								if dn:find("gem") or dn:find("diamond") then
									isGemCost = true
									break
								end
							end
						end
						local isRobux = F.hasRobuxIndicator(btn, btnTxt) or F.hasRobuxIndicator(par, parTxt)
						local isMaxed = btnTxt:find("max") or btnTxt:find("owned") or btnTxt:find("equipped") or btnTxt:find("locked")

						if matchesStat and isGemCost and not isRobux and not isMaxed then
							if F.fireGuiButton(btn) then
								bought = bought + 1
								ST.gemUpgradesBought = ST.gemUpgradesBought + 1
								task.wait(0.25)
							end
						end
					end
				end
			end
		end
	end)
	return bought
end

-- 4. SMART PERK CARD AUTO-PICKER (Top-Center Red Card Button -> Picks Best Growth/Speed/Mobility Perk!)
local PERK_PRIORITY_RULES = {
	{ score = 120, patterns = { "turbo", "boost x", "boost speed", "faster boost" } },
	{ score = 112, patterns = { "double dash", "triple dash", "dash with", "dash charge" } },
	{ score = 104, patterns = { "dash", "blink", "surge", "rush", "warp" } },
	{ score = 100, patterns = { "magnet", "vacuum", "pull", "pickup range", "attract" } },
	{ score = 96,  patterns = { "2x", "x2", "double", "grow", "size", "mass", "merge", "xp", "multiplier", "bonus" } },
	{ score = 92,  patterns = { "speed", "agility", "fast", "turn", "swift", "nitro" } },
	{ score = 88,  patterns = { "shield", "armor", "invinc", "bubble", "revive", "second chance" } },
	{ score = 78,  patterns = { "cooldown", "recharge", "tank", "energy", "stamina" } },
	{ score = 70,  patterns = { "freeze", "slow", "stun", "shock", "blast", "trail", "spike" } },
}

function F.scorePerkCard(rawText)
	local low = (rawText or ""):lower()
	-- Strip "replaces <perk>" text before matching PERK_PRIORITY_RULES so Shockwave ("Replaces Dash") NEVER matches "dash" for 104 pts!
	local matchLow = low:gsub("replaces%s+[%w%s]+", "")
	local best = 40
	for _, rule in ipairs(PERK_PRIORITY_RULES) do
		if F.strMatchesAny(matchLow, rule.patterns) then
			if rule.score > best then
				best = rule.score
			end
		end
	end
	-- Strong bonus for upgrading already-strong perks (e.g. Turbo II -> Turbo III, Double Dash!)
	if low:find("upgrade") then
		best = best + 14
	end
	-- Bonus for higher rarity tiers
	if low:find("secret") then
		best = best + 18
	elseif low:find("exotic") or low:find("mythic") then
		best = best + 10
	elseif low:find("legendary") or low:find("epic") then
		best = best + 6
	end
	-- Protect Dash! Never replace Dash with Shockwave / Decoy / weaker active gimmicks!
	if low:find("replaces dash") and not (matchLow:find("double dash") or matchLow:find("triple dash") or matchLow:find("blink") or matchLow:find("warp")) then
		best = best - 45
	end
	if matchLow:find("decoy") or matchLow:find("fake you") then
		best = best - 35
	end
	return best
end

function F.isNoPerkPickWaiting()
	local waitingNone = false
	pcall(function()
		for _, d in ipairs(MS:GetDescendants()) do
			if d:IsA("TextLabel") and d.Visible and F.isGuiTrulyVisible(d) then
				local low = (d.Text or ""):lower()
				if low:find("no pick waiting") or low:find("level up!") then
					waitingNone = true
					break
				end
			end
		end
	end)
	return waitingNone
end

function F.findPerkHudButton()
	local top = MS:FindFirstChild("HudScreen") and MS.HudScreen:FindFirstChild("Top")
	if not top then
		return nil, 0
	end
	local bestBtn, bestCount = nil, 0
	for _, ch in ipairs(top:GetDescendants()) do
		if ch:IsA("GuiButton") and F.isGuiTrulyVisible(ch) then
			local nLow = ch.Name:lower()
			local isKnownOther = nLow:find("stat") or nLow:find("playtime") or nLow:find("gift")
				or nLow:find("wheel") or nLow:find("spin") or nLow:find("setting") or nLow:find("shop") or nLow:find("store")
			if not isKnownOther then
				-- CRITICAL CHECK 1: Reject locked milestone icons showing "Lv 30", "Lv 45", etc.!
				local _, btnLow = F.collectGuiTextLower(ch)
				local isLockedText = (btnLow:find("lv") ~= nil) or (btnLow:find("level") ~= nil) or (btnLow:find("lock") ~= nil)
				-- CRITICAL CHECK 2: Reject if any visible Lock / Padlock icon exists inside the button!
				local hasVisibleLock = false
				if not isLockedText then
					for _, d in ipairs(ch:GetDescendants()) do
						local dn = d.Name:lower()
						if (dn:find("lock") or dn:find("padlock")) and d:IsA("GuiObject") and d.Visible and F.isVisibleWithin(d, ch) then
							hasVisibleLock = true
							break
						end
					end
				end

				if not isLockedText and not hasVisibleLock then
					-- CRITICAL CHECK 3: Only read a PURE-DIGITS pending count from a genuinely visible Badge (1..20)!
					local cntLbl = nil
					local badge = ch:FindFirstChild("Badge")
					if badge and F.isGuiTrulyVisible(badge) then
						cntLbl = badge:FindFirstChild("Count") or badge:FindFirstChildWhichIsA("TextLabel")
					else
						for _, d in ipairs(ch:GetDescendants()) do
							if d:IsA("TextLabel") and F.isGuiTrulyVisible(d) and (d.Text or ""):match("^%s*%d+%s*$") then
								cntLbl = d
								break
							end
						end
					end
					if cntLbl and F.isGuiTrulyVisible(cntLbl) then
						local pureNum = (cntLbl.Text or ""):match("^%s*(%d+)%s*$")
						local n = pureNum and tonumber(pureNum) or 0
						if n >= 1 and n <= 20 and (nLow:find("perk") or nLow:find("card") or nLow:find("abil") or nLow:find("skill") or nLow:find("power") or not bestBtn) then
							bestBtn = ch
							bestCount = n
							if nLow:find("perk") or nLow:find("card") or nLow:find("abil") then
								break
							end
						end
					end
				end
			end
		end
	end
	return bestBtn, bestCount
end

function F.findVisiblePerkCards()
	-- Look for the 3-card chooser screen (contains a visible "Later" button AND cards labeled Passive/Active/Exotic/Secret)
	local cards = {}
	local laterBtn = nil
	pcall(function()
		for _, d in ipairs(MS:GetDescendants()) do
			if d:IsA("GuiButton") and F.isGuiTrulyVisible(d) and d.AbsoluteSize.X >= 60 and d.AbsoluteSize.Y >= 34 then
				local raw, low = F.collectGuiTextLower(d)
				if low == "later" or low:find("^q%s*|%s*later") or (low:find("later") and d.AbsoluteSize.Y < 95) then
					laterBtn = d
				elseif d.AbsoluteSize.X >= 110 and d.AbsoluteSize.Y >= 140 then
					local looksLikeCard = low:find("passive") or low:find("active") or low:find("exotic")
						or low:find("secret") or low:find("upgrade!") or low:find("new!") or low:find("replaces ")
					if looksLikeCard and not F.hasRobuxIndicator(d, low) then
						cards[#cards + 1] = { btn = d, raw = raw, low = low, score = F.scorePerkCard(raw) }
					end
				end
			end
		end
	end)
	return cards, laterBtn
end

function F.closePerkScreen(laterBtn)
	if not laterBtn or not laterBtn.Parent then
		_, laterBtn = F.findVisiblePerkCards()
	end
	if laterBtn and laterBtn.Parent then
		F.fireGuiButton(laterBtn, false)
		task.wait(0.18)
		local rem = F.findVisiblePerkCards()
		if #rem > 0 then
			F.fireGuiButton(laterBtn, true)
			task.wait(0.18)
		end
	end
	return #F.findVisiblePerkCards() == 0
end

function F.checkAndPickBestPerk()
	if not OPT.autoPickPerks or ST.perkPickerBusy or ST.isFleeingState then
		return false
	end
	local now = os.clock()
	local curLvl = F.getCurrentLevelNum()

	-- Safety net: if Perk card preview is open on screen with "No pick waiting - level up!", close it IMMEDIATELY via "Later"!
	local cards, laterBtn = F.findVisiblePerkCards()
	if #cards > 0 and F.isNoPerkPickWaiting() then
		ST.perkPickerBusy = true
		F.closePerkScreen(laterBtn)
		ST.perkLockedAtLevel = curLvl
		ST.perkLockedUntil = os.clock() + 12.0
		ST.perkPickerBusy = false
		return false
	end

	-- Don't re-try while locked at the same level
	if curLvl == ST.perkLockedAtLevel and now < ST.perkLockedUntil and #cards == 0 then
		return false
	end
	if (now - ST.lastPerkCheckT) < 1.2 then
		return false
	end
	ST.lastPerkCheckT = now

	local openedByUs = false
	if #cards == 0 then
		local hudBtn, pending = F.findPerkHudButton()
		if not hudBtn or pending <= 0 then
			return false
		end
		ST.perkPickerBusy = true
		F.fireGuiButton(hudBtn, false)
		openedByUs = true
		task.wait(0.32)
		cards, laterBtn = F.findVisiblePerkCards()
	else
		ST.perkPickerBusy = true
	end

	if #cards > 0 then
		if F.isNoPerkPickWaiting() then
			F.closePerkScreen(laterBtn)
			ST.perkLockedAtLevel = curLvl
			ST.perkLockedUntil = os.clock() + 15.0
			ST.perkPickerBusy = false
			return false
		end

		table.sort(cards, function(a, b)
			return a.score > b.score
		end)
		local best = cards[1]
		local beforeSig = best.raw
		F.fireGuiButton(best.btn, false)
		task.wait(0.30)

		-- Verify whether the pick was ACTUALLY accepted (cards closed OR refreshed to a new roll, and no "No pick waiting" error!)
		local afterCards, afterLater = F.findVisiblePerkCards()
		local stillSameCard = false
		for _, c in ipairs(afterCards) do
			if c.raw == beforeSig then
				stillSameCard = true
				break
			end
		end

		if F.isNoPerkPickWaiting() or (#afterCards > 0 and stillSameCard) then
			-- Server rejected pick (locked preview) -> dismiss immediately with Later & back off until next level!
			F.closePerkScreen(afterLater or laterBtn)
			ST.perkLockedAtLevel = curLvl
			ST.perkLockedUntil = os.clock() + 15.0
			ST.perkPickerBusy = false
			return false
		end

		ST.lastPerkCheckT = os.clock() + 1.5
		ST.perkLockedAtLevel = -1
		ST.perksPickedCount = ST.perksPickedCount + 1
		ST.lastPerkPickedName = best.raw:sub(1, 36)
		F.logRoundEvent("perk_picked", {
			card = best.raw:sub(1, 64),
			score = best.score,
			options = #cards,
		})
		F.N("Perk Picked", best.raw:sub(1, 48))
		ST.perkPickerBusy = false
		return true
	end

	if openedByUs then
		ST.lastPerkCheckT = os.clock() + 3.0
	end
	ST.perkPickerBusy = false
	return false
end

-- 5. SMART ACTIVE PERK (DASH / DOUBLE DASH) AUTO-TRIGGER
C.dashBtnCache = { t = 0, btn = nil }
function F.findReadyActivePerkButton()
	local now = os.clock()
	local btn = C.dashBtnCache.btn
	if not (btn and btn.Parent and F.isGuiTrulyVisible(btn)) or (now - C.dashBtnCache.t) > 1.0 then
		C.dashBtnCache.t = now
		btn = nil
		pcall(function()
			local hud = MS:FindFirstChild("HudScreen") or MS
			for _, d in ipairs(hud:GetDescendants()) do
				if d:IsA("GuiButton") and F.isGuiTrulyVisible(d) and d.AbsoluteSize.X >= 45 and d.AbsoluteSize.Y >= 45 then
					local dn = d.Name:lower()
					local raw, low = F.collectGuiTextLower(d)
					local isBoost = dn:find("boost") or low:find("boost")
					local isPaid = F.hasRobuxIndicator(d, low) or low:find("free") or low:find("2x speed") or low:find("double")
					local isMenu = dn:find("menu") or dn:find("store") or dn:find("skin") or dn:find("quest") or dn:find("index")
					if not isBoost and not isPaid and not isMenu then
						-- Bottom-right action button (x > 50% screen, y > 45% screen) named Dash/Ability/Skill/Perk
						local vp = Cam and Cam.ViewportSize or Vector2.new(1280, 720)
						local pos = d.AbsolutePosition
						local inActionCorner = (pos.X > vp.X * 0.50) and (pos.Y > vp.Y * 0.45)
						if inActionCorner and (dn:find("dash") or dn:find("abil") or dn:find("skill") or dn:find("perk") or low:find("dash") or low:find("blink") or low:find("shield") or low:find("surge")) then
							btn = d
							break
						end
					end
				end
			end
		end)
		C.dashBtnCache.btn = btn
	end

	if not btn then
		ST.activePerkReady = false
		ST.activePerkName = "none"
		return nil, false
	end

	-- Check if currently on cooldown (e.g., overlay text shows a countdown number "5", "4", "3", "2", "1" or "0.8")
	local onCooldown = false
	local labelName = btn.Name
	pcall(function()
		for _, d in ipairs(btn:GetDescendants()) do
			if d:IsA("TextLabel") and d.Visible then
				local t = (d.Text or ""):gsub("%s+", "")
				if t ~= "" then
					if t:match("^%d+%.?%d*s?$") then
						local n = tonumber(t:match("^%d+%.?%d*"))
						-- Distinguish cooldown seconds ("5", "4", "3", "2", "1") from small charge badge if name mentions cooldown/timer
						local dn = d.Name:lower()
						if dn:find("cool") or dn:find("timer") or dn:find("cd") or d.AbsoluteSize.Y >= btn.AbsoluteSize.Y * 0.32 then
							if n and n > 0 then
								onCooldown = true
							end
						end
					elseif not t:match("^%d+$") then
						labelName = t
					end
				end
			end
		end
	end)

	ST.activePerkName = labelName
	ST.activePerkReady = not onCooldown
	return btn, not onCooldown
end

function F.tryUseActivePerk(me, myStableSz, activeMode, dir, targetDist, now)
	if not OPT.autoUseActivePerk then
		return false
	end
	if (now - ST.lastDashUseT) < 0.70 then
		return false
	end
	local btn, ready = F.findReadyActivePerkButton()
	if not btn or not ready then
		return false
	end
	if not dir or not ST.currentHeading then
		return false
	end

	local alignDot = ST.currentHeading.X * dir.X + ST.currentHeading.Z * dir.Z
	local mp = me.Position
	local myHalf = (myStableSz or me.Size.X) * 0.5 + 1.8
	local fwdWall = F.wallClearanceLong(genv.MERGE_WORLD, mp.X, mp.Z, ST.currentHeading.X, ST.currentHeading.Z, myHalf, 120)

	local shouldFire = false
	local dashReason = nil
	local pNameLow = (ST.activePerkName or ""):lower()
	local isAoEPerk = pNameLow:find("shockwave") or pNameLow:find("nova") or pNameLow:find("blast") or pNameLow:find("pulse") or pNameLow:find("freeze") or pNameLow:find("stun")
	local isDefensePerk = pNameLow:find("bubble") or pNameLow:find("shield") or pNameLow:find("invinc") or pNameLow:find("untouch") or pNameLow:find("armor")

	if isDefensePerk then
		-- Defensive shields (like Bubble: 2s untouchable) ONLY fire when a real lethal threat is closing nearby!
		if (activeMode == "EMERGENCY" or activeMode == "JUKE-2X" or activeMode == "PINCER-EVADE" or activeMode == "RING-EVADE") then
			if ST.lastRealNeckGap <= 65 then
				shouldFire = true
				dashReason = "defense_shield_escape"
			end
		end
	elseif isAoEPerk then
		-- Shockwave only knocks cubes off SMALLER snakes; NEVER fire it while fleeing bigger snakes (risks triggering combat tag!)
		local isShockwave = pNameLow:find("shockwave") ~= nil
		if (not isShockwave) and (activeMode == "EMERGENCY" or activeMode == "JUKE-2X" or activeMode == "PINCER-EVADE" or activeMode == "RING-EVADE") then
			if ST.lastRealNeckGap <= 55 then
				shouldFire = true
				dashReason = "close_aoe_escape"
			end
		elseif activeMode == "HUNT" and targetDist and targetDist <= 38 then
			shouldFire = true
			dashReason = "close_aoe_hunt"
		end
	elseif activeMode == "EMERGENCY" or activeMode == "JUKE-2X" or activeMode == "PINCER-EVADE" or activeMode == "RING-EVADE" then
		-- Escape dash when aligned with safe escape direction and clear of walls!
		if alignDot > 0.72 and fwdWall >= 58 then
			shouldFire = true
			dashReason = "escape_" .. activeMode
		end
	elseif activeMode == "HUNT" then
		-- Lunge-kill dash straight through enemy's head!
		if targetDist and targetDist >= 22 and targetDist <= 145 and alignDot > 0.88 and fwdWall >= 62 then
			shouldFire = true
			dashReason = "hunt_lunge"
		end
	elseif activeMode == "DICE" or activeMode == "GIFT" then
		-- Burst sprint toward DiceNormal or Small Gift!
		if targetDist and targetDist >= 55 and alignDot > 0.90 and fwdWall >= 72 then
			shouldFire = true
			dashReason = "pickup_sprint"
		end
	end

	if shouldFire then
		ST.lastDashUseT = now
		local ok = F.fireGuiButton(btn)
		if not ok then
			pcall(Ctl.press, "ability", true)
			pcall(Ctl.press, "ability", false)
			pcall(Ctl.press, "dash", true)
			pcall(Ctl.press, "dash", false)
		end
		F.logRoundEvent("perk_used", { name = ST.activePerkName, reason = dashReason, dist = targetDist and F.round1(targetDist) or nil })
		return true
	end
	return false
end

-- Diagnostic UI Dumper (helps verify exact button names for Wheel / Perks / Gem Upgrades if needed)
function F.buildUiScreensDump()
	local out = { scriptVersion = CONFIG.SCRIPT_VERSION, screens = {} }
	pcall(function()
		for _, ch in ipairs(MS:GetChildren()) do
			local btns = {}
			for _, d in ipairs(ch:GetDescendants()) do
				if d:IsA("GuiButton") and #btns < 25 then
					local raw = F.collectGuiTextLower(d)
					btns[#btns + 1] = {
						name = d.Name,
						parent = d.Parent and d.Parent.Name or "",
						vis = F.isGuiTrulyVisible(d),
						text = raw:sub(1, 50),
					}
				end
			end
			out.screens[#out.screens + 1] = { name = ch.Name, class = ch.ClassName, buttons = btns }
		end
	end)
	return out
end


-- =========================================================
-- BLACK-BOX FLIGHT RECORDER & PERSISTENT JSON ROUND LOGGER
-- =========================================================
ST.fsSupported = (type(writefile) == "function" and type(readfile) == "function")
ST.logStatusText = ST.fsSupported and ("Log: ready (" .. CONFIG.LOG_FILE .. ")") or "Log: memory/clipboard only"
ST.loggedRoundsCount = 0
C.inMemoryRounds = {}
ST.activeRound = nil

function F.getCurrentLevelNum()
	local ok, txt = pcall(function()
		return MS.HudScreen.Top.Level.Text
	end)
	if ok and type(txt) == "string" then
		return tonumber(txt:match("%d+")) or 0
	end
	return 0
end

function F.readKillerNameFromUI()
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


-- =========================================================
-- PURE-LUAU RFC-1951 DEFLATE + CRC32 + PKZIP TELEMETRY ARCHIVER (MergeIO_Logs.zip)
-- Compresses MergeIO_Logs/*.json (~70%+ size reduction) into a standard .zip file with 0ms stutter!
-- =========================================================
local ZIP_BYTE_CHAR = {}
for b = 0, 255 do
	ZIP_BYTE_CHAR[b] = string.char(b)
end

local ZIP_CRC_TABLE = {}
for i = 0, 255 do
	local c = i
	for _ = 1, 8 do
		if bit32.band(c, 1) ~= 0 then
			c = bit32.bxor(0xEDB88320, bit32.rshift(c, 1))
		else
			c = bit32.rshift(c, 1)
		end
	end
	ZIP_CRC_TABLE[i] = c
end

local function zipRevBits(val, nbits)
	local r = 0
	for _ = 1, nbits do
		r = bit32.bor(bit32.lshift(r, 1), bit32.band(val, 1))
		val = bit32.rshift(val, 1)
	end
	return r
end

local ZIP_LIT_CODE = {}
local ZIP_LIT_LEN = {}
for s = 0, 143 do
	ZIP_LIT_CODE[s], ZIP_LIT_LEN[s] = zipRevBits(0x30 + s, 8), 8
end
for s = 144, 255 do
	ZIP_LIT_CODE[s], ZIP_LIT_LEN[s] = zipRevBits(0x190 + (s - 144), 9), 9
end
for s = 256, 279 do
	ZIP_LIT_CODE[s], ZIP_LIT_LEN[s] = zipRevBits(s - 256, 7), 7
end
for s = 280, 287 do
	ZIP_LIT_CODE[s], ZIP_LIT_LEN[s] = zipRevBits(0xC0 + (s - 280), 8), 8
end

local ZIP_LEN_BASE = {
	3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
	35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
}
local ZIP_LEN_EXTRA = {
	0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
	3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
}
local ZIP_LEN_SYM = {}
local ZIP_LEN_EB = {}
local ZIP_LEN_EV = {}
for idx = 1, 29 do
	local base = ZIP_LEN_BASE[idx]
	local eb = ZIP_LEN_EXTRA[idx]
	local span = (idx == 29) and 1 or bit32.lshift(1, eb)
	for off = 0, span - 1 do
		local l = base + off
		if l <= 258 then
			ZIP_LEN_SYM[l] = 256 + idx
			ZIP_LEN_EB[l] = eb
			ZIP_LEN_EV[l] = off
		end
	end
end

local ZIP_DIST_BASE = {
	1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
	257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
}
local ZIP_DIST_EXTRA = {
	0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
	7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
}
local ZIP_DIST_CODE_REV = {}
for i = 1, 30 do
	ZIP_DIST_CODE_REV[i] = zipRevBits(i - 1, 5)
end

local function zipU16(v)
	return ZIP_BYTE_CHAR[bit32.band(v, 0xFF)] .. ZIP_BYTE_CHAR[bit32.band(bit32.rshift(v, 8), 0xFF)]
end

local function zipU32(v)
	return ZIP_BYTE_CHAR[bit32.band(v, 0xFF)]
		.. ZIP_BYTE_CHAR[bit32.band(bit32.rshift(v, 8), 0xFF)]
		.. ZIP_BYTE_CHAR[bit32.band(bit32.rshift(v, 16), 0xFF)]
		.. ZIP_BYTE_CHAR[bit32.band(bit32.rshift(v, 24), 0xFF)]
end

function F.crc32(str, yieldAsync)
	local crc = 0xFFFFFFFF
	local n = #str
	local sbyte = string.byte
	local bxor, band, rshift = bit32.bxor, bit32.band, bit32.rshift
	local tbl = ZIP_CRC_TABLE
	for i = 1, n do
		local b = sbyte(str, i)
		crc = bxor(tbl[band(bxor(crc, b), 0xFF)], rshift(crc, 8))
		if yieldAsync and (i % 49152) == 0 then
			task.wait()
		end
	end
	return bxor(crc, 0xFFFFFFFF)
end

function F.deflateFixed(str, yieldAsync)
	local n = #str
	local sbyte = string.byte
	local bor, band, bxor, lshift, rshift = bit32.bor, bit32.band, bit32.bxor, bit32.lshift, bit32.rshift
	local bchar = ZIP_BYTE_CHAR
	local litCode, litLen = ZIP_LIT_CODE, ZIP_LIT_LEN
	local lenSym, lenEB, lenEV = ZIP_LEN_SYM, ZIP_LEN_EB, ZIP_LEN_EV
	local distBase, distExtra, distRev = ZIP_DIST_BASE, ZIP_DIST_EXTRA, ZIP_DIST_CODE_REV

	local out = {}
	local outN = 0
	local bitbuf = 0
	local bitcnt = 0

	local function putBits(val, nbits)
		bitbuf = bor(bitbuf, lshift(val, bitcnt))
		bitcnt = bitcnt + nbits
		while bitcnt >= 8 do
			outN = outN + 1
			out[outN] = bchar[band(bitbuf, 0xFF)]
			bitbuf = rshift(bitbuf, 8)
			bitcnt = bitcnt - 8
		end
	end

	-- BFINAL=1, BTYPE=01 (Fixed Huffman) -> 0b011 = 3
	putBits(3, 3)

	local head = {}
	local i = 1
	local limit = n - 2
	local nextYield = 24576

	while i <= n do
		local bestLen = 0
		local bestDist = 0
		if i <= limit then
			local b0, b1, b2 = sbyte(str, i, i + 2)
			local h = band(bxor(bxor(lshift(b0, 10), lshift(b1, 5)), b2), 0x7FFF)
			local prev = head[h]
			head[h] = i
			if prev then
				local dist = i - prev
				if dist >= 1 and dist <= 32768 then
					local p0, p1, p2 = sbyte(str, prev, prev + 2)
					if p0 == b0 and p1 == b1 and p2 == b2 then
						local maxL = n - i + 1
						if maxL > 258 then
							maxL = 258
						end
						local ml = 3
						while ml < maxL and sbyte(str, prev + ml) == sbyte(str, i + ml) do
							ml = ml + 1
						end
						bestLen = ml
						bestDist = dist
					end
				end
			end
		end

		if bestLen >= 3 then
			local sym = lenSym[bestLen]
			putBits(litCode[sym], litLen[sym])
			local eb = lenEB[bestLen]
			if eb > 0 then
				putBits(lenEV[bestLen], eb)
			end
			-- Binary search over 30 distance buckets (1-indexed)
			local lo, hi = 1, 30
			while lo < hi do
				local mid = rshift(lo + hi + 1, 1)
				if distBase[mid] <= bestDist then
					lo = mid
				else
					hi = mid - 1
				end
			end
			putBits(distRev[lo], 5)
			local deb = distExtra[lo]
			if deb > 0 then
				putBits(bestDist - distBase[lo], deb)
			end
			if i + 1 <= limit then
				local c0, c1, c2 = sbyte(str, i + 1, i + 3)
				if c2 then
					head[band(bxor(bxor(lshift(c0, 10), lshift(c1, 5)), c2), 0x7FFF)] = i + 1
				end
			end
			i = i + bestLen
		else
			local lit = sbyte(str, i)
			putBits(litCode[lit], litLen[lit])
			i = i + 1
		end

		if yieldAsync and i >= nextYield then
			nextYield = i + 24576
			task.wait()
		end
	end

	-- End-of-block symbol 256
	putBits(litCode[256], litLen[256])
	if bitcnt > 0 then
		outN = outN + 1
		out[outN] = bchar[band(bitbuf, 0xFF)]
	end
	return table.concat(out)
end

function F.buildZipArchive(entries, yieldAsync)
	local dt = os.date("*t")
	local dosTime = 0
	local dosDate = 0
	if type(dt) == "table" then
		dosTime = bit32.bor(
			bit32.lshift(dt.hour or 0, 11),
			bit32.lshift(dt.min or 0, 5),
			math.floor((dt.sec or 0) / 2)
		)
		local yr = math.max(0, (dt.year or 2026) - 1980)
		dosDate = bit32.bor(
			bit32.lshift(yr, 9),
			bit32.lshift(dt.month or 1, 5),
			dt.day or 1
		)
	end

	local localParts = {}
	local centralParts = {}
	local offset = 0

	for _, ent in ipairs(entries) do
		local name = ent.name
		local raw = ent.data or ""
		local rawLen = #raw
		local crc = F.crc32(raw, yieldAsync)

		local method = 0
		local payload = raw
		if rawLen >= 64 then
			local okDef, comp = pcall(F.deflateFixed, raw, yieldAsync)
			if okDef and type(comp) == "string" and #comp < rawLen then
				method = 8
				payload = comp
			end
		end
		local compLen = #payload

		local lfh = string.char(80, 75, 3, 4)
			.. zipU16(20) .. zipU16(0) .. zipU16(method)
			.. zipU16(dosTime) .. zipU16(dosDate)
			.. zipU32(crc) .. zipU32(compLen) .. zipU32(rawLen)
			.. zipU16(#name) .. zipU16(0)
			.. name

		localParts[#localParts + 1] = lfh
		localParts[#localParts + 1] = payload

		local cdh = string.char(80, 75, 1, 2)
			.. zipU16(20) .. zipU16(20) .. zipU16(0) .. zipU16(method)
			.. zipU16(dosTime) .. zipU16(dosDate)
			.. zipU32(crc) .. zipU32(compLen) .. zipU32(rawLen)
			.. zipU16(#name) .. zipU16(0) .. zipU16(0)
			.. zipU16(0) .. zipU16(0) .. zipU32(0) .. zipU32(offset)
			.. name

		centralParts[#centralParts + 1] = cdh
		offset = offset + #lfh + compLen
	end

	local cdStr = table.concat(centralParts)
	local eocd = string.char(80, 75, 5, 6)
		.. zipU16(0) .. zipU16(0)
		.. zipU16(#entries) .. zipU16(#entries)
		.. zipU32(#cdStr) .. zipU32(offset)
		.. zipU16(0)

	return table.concat(localParts) .. cdStr .. eocd
end

function F.writeVerifiedZipFile(path, zipBytes)
	local okW, errW = pcall(writefile, path, zipBytes)
	if not okW then
		return false, "writefile err: " .. tostring(errW):sub(1, 70)
	end
	local okR, readBack = pcall(readfile, path)
	if not okR or type(readBack) ~= "string" then
		return false, "readback failed"
	end
	if #readBack ~= #zipBytes then
		-- Executor truncated binary NUL bytes (C-string writefile) — remove broken zip!
		if type(delfile) == "function" then
			pcall(delfile, path)
		end
		return false, ("binary truncated (%d/%d bytes)"):format(#readBack, #zipBytes)
	end
	return true, nil
end

function F.compressTelemetryLogsNow(sync)
	if not ST.fsSupported then
		ST.lastZipError = "filesystem unsupported"
		return false, 0, 0, ST.lastZipError
	end
	if ST.zipBusy then
		ST.zipDirty = true
		return false, ST.lastZipBytes, ST.lastZipRawBytes, "busy"
	end
	ST.zipBusy = true
	ST.zipDirty = false

	pcall(function()
		if type(isfolder) == "function" and type(makefolder) == "function" then
			if not isfolder(CONFIG.LOG_FOLDER) then
				makefolder(CONFIG.LOG_FOLDER)
			end
		end
	end)

	local targetFiles = {
		CONFIG.LOG_FILE,
		CONFIG.LIVE_LOG_FILE,
		CONFIG.VISITED_SERVERS_FILE,
		CONFIG.HANDOFF_FILE,
	}
	local entries = {}
	local rawTotal = 0
	for _, path in ipairs(targetFiles) do
		local okR, content = pcall(readfile, path)
		if okR and type(content) == "string" and #content > 0 then
			entries[#entries + 1] = { name = path, data = content }
			rawTotal = rawTotal + #content
		end
	end

	if #entries == 0 then
		ST.zipBusy = false
		ST.lastZipError = "no log files yet"
		return false, 0, 0, ST.lastZipError
	end

	local okFinal = false
	local outBytes = 0
	local outErr = nil

	-- 1. Try writing a real verified PKZIP archive (inside MergeIO_Logs/ + root mirror) unless executor is known to block binary/.zip
	if not ST.zipBinaryBlocked then
		local yieldAsync = not sync
		local okZip, zipBytes = pcall(F.buildZipArchive, entries, yieldAsync)
		if okZip and type(zipBytes) == "string" and #zipBytes > 22 then
			local okW, errW = F.writeVerifiedZipFile(CONFIG.ZIP_FILE, zipBytes)
			if okW then
				okFinal = true
				outBytes = #zipBytes
				ST.lastZipMode = "zip"
				ST.lastZipError = nil
				-- Best-effort mirror at workspace root as well
				pcall(F.writeVerifiedZipFile, CONFIG.ZIP_ROOT_MIRROR, zipBytes)
				local kbZip = math.max(1, math.floor(#zipBytes / 1024 + 0.5))
				ST.logStatusText = ("Rounds: %d | %s (%dKB)"):format(ST.loggedRoundsCount, CONFIG.ZIP_FILE, kbZip)
			else
				outErr = errW
				if errW and (errW:find("truncated") or errW:lower():find("extension") or errW:lower():find("blocked") or errW:lower():find("invalid")) then
					ST.zipBinaryBlocked = true
				end
			end
		else
			outErr = "zip encode err: " .. tostring(zipBytes):sub(1, 70)
		end
	else
		outErr = "executor blocks binary .zip"
	end

	-- 2. Guaranteed 1-file fallback if executor blocks .zip or truncates binary NULs: MergeIO_Logs/all_logs_bundle.json!
	if not okFinal then
		local bundle = {
			schemaVersion = "bundle-1.0",
			scriptVersion = CONFIG.SCRIPT_VERSION,
			createdAt = os.date("!%Y-%m-%dT%H:%M:%SZ"),
			zipFallbackReason = outErr,
			files = {},
		}
		for _, ent in ipairs(entries) do
			bundle.files[ent.name] = ent.data
		end
		local okEnc, encStr = pcall(function() return HttpService:JSONEncode(bundle) end)
		if okEnc and type(encStr) == "string" then
			local okBW, errBW = pcall(writefile, CONFIG.BUNDLE_FILE, encStr)
			if okBW then
				okFinal = true
				outBytes = #encStr
				ST.lastZipMode = "bundle"
				ST.lastZipError = outErr
				local kbB = math.max(1, math.floor(#encStr / 1024 + 0.5))
				ST.logStatusText = ("Rounds: %d | %s (%dKB, zip blocked)"):format(ST.loggedRoundsCount, CONFIG.BUNDLE_FILE, kbB)
			else
				outErr = tostring(outErr) .. " | bundle err: " .. tostring(errBW):sub(1, 50)
			end
		end
	end

	if okFinal then
		ST.lastZipClock = os.clock()
		ST.lastZipBytes = outBytes
		ST.lastZipRawBytes = rawTotal
	else
		ST.lastZipError = outErr
		ST.logStatusText = ("Rounds: %d | ZIP err: %s"):format(ST.loggedRoundsCount, tostring(outErr):sub(1, 48))
	end

	ST.zipBusy = false
	if ST.zipDirty and OPT.autoZipLogs and ST.alive then
		ST.zipDirty = false
		task.spawn(F.compressTelemetryLogsNow, false)
	end
	return okFinal, outBytes, rawTotal, outErr
end

function F.scheduleTelemetryZip(forceImmediate, sync)
	if not OPT.autoZipLogs or not ST.fsSupported then
		return
	end
	local now = os.clock()
	if not forceImmediate and (now - ST.lastZipClock) < CONFIG.ZIP_LIVE_INTERVAL_SEC then
		return
	end
	ST.lastZipClock = now
	if sync then
		pcall(F.compressTelemetryLogsNow, true)
	else
		task.spawn(F.compressTelemetryLogsNow, false)
	end
end


function F.loadStoredLogStore()
	local store = {
		schemaVersion = "2.0",
		scriptVersion = CONFIG.SCRIPT_VERSION,
		rounds = C.inMemoryRounds,
	}
	if ST.fsSupported then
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
					store.schemaVersion = "2.0"
					store.scriptVersion = CONFIG.SCRIPT_VERSION
					C.inMemoryRounds = store.rounds
				end
			end
		end
	end
	ST.loggedRoundsCount = #store.rounds
	return store
end

function F.persistLogStore(store)
	while #store.rounds > CONFIG.MAX_STORED_ROUNDS do
		table.remove(store.rounds, 1)
	end
	C.inMemoryRounds = store.rounds
	ST.loggedRoundsCount = #store.rounds

	if not ST.fsSupported then
		ST.logStatusText = ("Rounds: %d (memory — tap Copy JSON)"):format(ST.loggedRoundsCount)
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
		ST.logStatusText = ("Rounds: %d | Saved to %s"):format(ST.loggedRoundsCount, CONFIG.LOG_FILE)
		F.scheduleTelemetryZip(true, false)
		return true
	else
		ST.logStatusText = ("Rounds: %d (write err — use Copy JSON)"):format(ST.loggedRoundsCount)
		return false
	end
end

pcall(function()
	local st = F.loadStoredLogStore()
	if ST.fsSupported then
		ST.logStatusText = ("Rounds: %d | File: %s"):format(#st.rounds, CONFIG.LOG_FILE)
	end
end)

function F.snapshotMergeState()
	if type(genv.MERGE_STATE) ~= "table" then
		return nil
	end
	local snap = {}
	for k, v in pairs(genv.MERGE_STATE) do
		if type(v) == "number" then
			snap[tostring(k)] = F.round2(v)
		elseif type(v) == "boolean" or type(v) == "string" then
			snap[tostring(k)] = v
		end
	end
	return snap
end

function F.logRoundEvent(evType, data)
	if not ST.activeRound then
		return
	end
	local evs = ST.activeRound.events
	if #evs >= CONFIG.MAX_ROUND_EVENTS then
		-- Preserve critical error & pickup_missed events by evicting oldest non-error event if full
		if evType == "lua_error" or evType == "pickup_missed" then
			local removed = false
			for i = 1, #evs do
				if evs[i].type ~= "lua_error" and evs[i].type ~= "pickup_missed" then
					table.remove(evs, i)
					removed = true
					break
				end
			end
			if not removed then
				ST.activeRound.eventsDropped = ST.activeRound.eventsDropped + 1
				return
			end
		else
			ST.activeRound.eventsDropped = ST.activeRound.eventsDropped + 1
			return
		end
	end
	local entry = {
		t = F.round1(os.clock() - ST.activeRound.startedClock),
		type = evType,
	}
	if type(data) == "table" then
		for k, v in pairs(data) do
			entry[k] = v
		end
	end
	evs[#evs + 1] = entry
	if evType ~= "user_action" then
		local liveEv = { kind = "event" }
		for k, v in pairs(entry) do
			liveEv[k] = v
		end
		local urgent = (evType == "pickup_missed" or evType == "pickup_collected" or evType == "lua_error" or evType == "near_miss" or evType == "rank_change")
		F.appendLiveLine(liveEv, false, nil, urgent)
	end
end

function F.logLuaError(where, err)
	local msg = tostring(err or "unknown error"):sub(1, 180)
	local key = tostring(where) .. "|" .. msg
	if not ST.activeRound then
		return
	end
	ST.activeRound.stats.luaErrorCount = ST.activeRound.stats.luaErrorCount + 1
	local rec = ST.activeRound.errorMap[key]
	if rec then
		rec.count = rec.count + 1
		rec.lastT = F.round1(os.clock() - ST.activeRound.startedClock)
	else
		rec = {
			where = tostring(where),
			msg = msg,
			count = 1,
			firstT = F.round1(os.clock() - ST.activeRound.startedClock),
			lastT = F.round1(os.clock() - ST.activeRound.startedClock),
		}
		ST.activeRound.errorMap[key] = rec
		ST.activeRound.errors[#ST.activeRound.errors + 1] = rec
		F.logRoundEvent("lua_error", { where = rec.where, msg = msg })
	end
end


-- =========================================================
-- REAL-TIME LIVE ROUND TELEMETRY (MergeIO_Logs/live_round.json)
-- Streams every tick & event live while alive with [USER] vs [BOT] prefix!
-- =========================================================
function F.isUserInterveningNow(now)
	now = now or os.clock()
	local botActive = OPT.godFarm or OPT.playOn or OPT.godOn or OPT.auraOn
	if not botActive then
		return true, "manual_control"
	end
	-- Keyboard steer keys are intentional user overrides; mobile touch drags while bot drives are camera pans (logged as touchCam)
	if ST.lastUserInputT > 0 and (now - ST.lastUserInputT) <= 1.25 then
		local k = ST.lastUserInputKind or ""
		if k:sub(1, 4) == "key_" then
			return true, k
		end
	end
	return false, nil
end

function F.flushLiveTelemetry(force)
	if not OPT.liveTelemetry or not ST.fsSupported then
		return
	end
	if #C.livePendingLines == 0 then
		return
	end
	local now = os.clock()
	if not force and (now - ST.liveLastFlushT) < CONFIG.LIVE_FLUSH_SEC then
		return
	end
	ST.liveLastFlushT = now

	local chunk = table.concat(C.livePendingLines, "\n") .. "\n"
	C.livePendingLines = {}

	local okW = pcall(function()
		if type(isfolder) == "function" and type(makefolder) == "function" then
			if not isfolder(CONFIG.LOG_FOLDER) then
				makefolder(CONFIG.LOG_FOLDER)
			end
		end
		if ST.appendSupported and ST.liveFileReady then
			appendfile(CONFIG.LIVE_LOG_FILE, chunk)
		else
			writefile(CONFIG.LIVE_LOG_FILE, table.concat(C.liveAllLines, "\n") .. "\n")
			ST.liveFileReady = true
		end
	end)
	if okW then
		ST.liveFileReady = true
		F.scheduleTelemetryZip(false, false)
	end
end

function F.appendLiveLine(recordTbl, forceUser, userReasonOverride, flushNow)
	if not OPT.liveTelemetry then
		return
	end
	local now = os.clock()
	local isUser, autoReason = F.isUserInterveningNow(now)
	if forceUser then
		isUser = true
		autoReason = userReasonOverride or autoReason or "user_action"
	end
	local prefix = isUser and "[USER] " or "[BOT] "
	recordTbl.actor = isUser and "USER" or "BOT"
	if isUser and autoReason then
		recordTbl.userReason = autoReason
	end
	if ST.activeRound and not recordTbl.t then
		recordTbl.t = F.round2(now - ST.activeRound.startedClock)
	end

	local okEnc, encoded = pcall(function()
		return HttpService:JSONEncode(recordTbl)
	end)
	if not okEnc or type(encoded) ~= "string" then
		return
	end

	local line = prefix .. encoded
	C.livePendingLines[#C.livePendingLines + 1] = line
	C.liveAllLines[#C.liveAllLines + 1] = line
	-- Cap in-memory mirror at 2500 lines (file on disk via appendfile keeps full round!)
	if #C.liveAllLines > 2500 then
		table.remove(C.liveAllLines, 1)
	end
	ST.liveLinesWritten = ST.liveLinesWritten + 1

	if flushNow or #C.livePendingLines >= 10 then
		F.flushLiveTelemetry(true)
	else
		F.flushLiveTelemetry(false)
	end
end

function F.resetLiveTelemetryFile(me)
	C.livePendingLines = {}
	C.liveAllLines = {}
	ST.liveLinesWritten = 0
	ST.liveLastFlushT = os.clock()
	ST.liveLastTickLogT = 0
	ST.liveFileReady = false

	if not OPT.liveTelemetry then
		return
	end
	local now = os.clock()
	local ex = me and F.getMyExactValue(me) or nil
	local hdr = {
		kind = "round_start",
		scriptVersion = CONFIG.SCRIPT_VERSION,
		startedAt = os.date("!%Y-%m-%dT%H:%M:%SZ"),
		level = F.getCurrentLevelNum(),
		startSizeX = me and F.round2(F.getStableSizeX(me, now)) or 0,
		startVal = ex and F.formatShort(ex) or nil,
		pos = me and { x = F.round1(me.Position.X), z = F.round1(me.Position.Z) } or nil,
		stateSnapshot = F.snapshotMergeState(),
		t = 0,
	}
	local isUser, reason = F.isUserInterveningNow(now)
	hdr.actor = isUser and "USER" or "BOT"
	if isUser and reason then
		hdr.userReason = reason
	end
	local okEnc, encoded = pcall(function()
		return HttpService:JSONEncode(hdr)
	end)
	if not okEnc then
		return
	end
	local line = (isUser and "[USER] " or "[BOT] ") .. encoded
	C.liveAllLines[1] = line
	ST.liveLinesWritten = 1

	if ST.fsSupported then
		pcall(function()
			if type(isfolder) == "function" and type(makefolder) == "function" then
				if not isfolder(CONFIG.LOG_FOLDER) then
					makefolder(CONFIG.LOG_FOLDER)
				end
			end
			writefile(CONFIG.LIVE_LOG_FILE, line .. "\n")
			ST.liveFileReady = true
		end)
	end
end

function F.logUserAction(actionName, extra)
	local payload = {
		kind = "event",
		type = "user_action",
		action = tostring(actionName),
	}
	if type(extra) == "table" then
		for k, v in pairs(extra) do
			payload[k] = v
		end
	end
	F.logRoundEvent("user_action", payload)
	F.appendLiveLine(payload, true, tostring(actionName), true)
end

local STEER_KEYS = {
	[Enum.KeyCode.W] = true, [Enum.KeyCode.A] = true, [Enum.KeyCode.S] = true, [Enum.KeyCode.D] = true,
	[Enum.KeyCode.Up] = true, [Enum.KeyCode.Down] = true, [Enum.KeyCode.Left] = true, [Enum.KeyCode.Right] = true,
	[Enum.KeyCode.Space] = true, [Enum.KeyCode.LeftShift] = true,
}

function F.installUserInputWatcher()
	if ST.inputBeganConn then
		return
	end
	ST.inputBeganConn = UIS.InputBegan:Connect(function(input, gameProcessed)
		if not ST.alive then
			return
		end
		local it = input.UserInputType
		if it == Enum.UserInputType.Touch then
			if not gameProcessed then
				ST.lastUserInputT = os.clock()
				ST.lastUserInputKind = "touch_steer"
			end
		elseif it == Enum.UserInputType.MouseButton1 or it == Enum.UserInputType.MouseButton2 then
			if not gameProcessed then
				ST.lastUserInputT = os.clock()
				ST.lastUserInputKind = "mouse_input"
			end
		elseif it == Enum.UserInputType.Keyboard and STEER_KEYS[input.KeyCode] then
			if not gameProcessed then
				ST.lastUserInputT = os.clock()
				ST.lastUserInputKind = "key_" .. input.KeyCode.Name
			end
		end
	end)
	ST.inputChangedConn = UIS.InputChanged:Connect(function(input, gameProcessed)
		if not ST.alive or gameProcessed then
			return
		end
		if input.UserInputType == Enum.UserInputType.Touch then
			ST.lastUserInputT = os.clock()
			ST.lastUserInputKind = "touch_drag"
		end
	end)
end

function F.beginNewRound(me)
	local now = os.clock()
	ST.lastKnownMyExact = nil
	local ex = F.getMyExactValue(me)
	local stSz = F.getStableSizeX(me, now)
	ST.activeRound = {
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
		startLevel = F.getCurrentLevelNum(),
		endLevel = F.getCurrentLevelNum(),
		lastSampleT = 0,
		lastStepClock = now,
		lastNearMissT = 0,
		lastStateCheckT = now,
		lastRankLogT = now,
		lastLoggedRank = ST.currentLeaderboardRank,
		lastLoggedStrat = ST.currentStrategyMode,
		lastPos = { x = me.Position.X, z = me.Position.Z },
		lastArena = nil,
		lastThreats = {},
		replay = {},
		events = {},
		eventsDropped = 0,
		errors = {},
		errorMap = {},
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
			pickupsCollected = 0,
			pickupsMissed = 0,
			diceCollected = 0,
			diceMissed = 0,
			giftsCollected = 0,
			giftsMissed = 0,
			orbsCollected = 0,
			orbsMissed = 0,
			nearMissCount = 0,
			luaErrorCount = 0,
			maxSpeedObserved = 0,
			maxThreatSpeedObserved = 0,
			minFpsObserved = 999,
			maxFrameDtMs = 0,
		},
		prevTargetPart = nil,
		prevTargetRoot = nil,
		prevTargetWasSnake = false,
		prevTargetKind = "none",
		prevTargetLabel = "",
		prevTargetDist = 1e9,
		prevTargetBestDist = 1e9,
		prevTargetStartT = now,
		prevTargetSz = 0,
		prevTargetY = 0,
		prevTargetPos = nil,
		stateSnapshot = F.snapshotMergeState(),
		stateRef = genv.MERGE_STATE,
		latestStateSnapshot = nil,
	}
	F.resetLiveTelemetryFile(me)
end

function F.recordPickupOutcome(collected, kind, label, minDist, distNow, itemY, myY, mySz, travelSec, reason, extraDiag)
	if not ST.activeRound then
		return
	end
	local st = ST.activeRound.stats
	if collected then
		st.pickupsCollected = st.pickupsCollected + 1
		if kind == "dice" then
			st.diceCollected = st.diceCollected + 1
		elseif kind == "gift" then
			st.giftsCollected = st.giftsCollected + 1
		elseif kind == "powerup" then
			st.orbsCollected = st.orbsCollected + 1
		end
		F.logRoundEvent("pickup_collected", {
			kind = kind,
			label = label ~= "" and label or kind,
			minDist = F.round1(minDist or 0),
			y = F.round1(itemY or 0),
			myY = F.round1(myY or 0),
			travelSec = F.round1(travelSec or 0),
		})
	else
		st.pickupsMissed = st.pickupsMissed + 1
		if kind == "dice" then
			st.diceMissed = st.diceMissed + 1
		elseif kind == "gift" then
			st.giftsMissed = st.giftsMissed + 1
		elseif kind == "powerup" then
			st.orbsMissed = st.orbsMissed + 1
		end
		local ev = {
			kind = kind,
			label = label ~= "" and label or kind,
			minDist = F.round1(minDist or 0),
			distNow = F.round1(distNow or 0),
			y = F.round1(itemY or 0),
			myY = F.round1(myY or 0),
			mySz = F.round2(mySz or 0),
			stillExists = true,
			reason = reason or "still_present_after_pass",
		}
		if type(extraDiag) == "table" then
			for k, v in pairs(extraDiag) do
				ev[k] = v
			end
		end
		F.logRoundEvent("pickup_missed", ev)
	end
end

function F.recordRoundTick(me, myStableSz, modeName, wantBoost, escDir, target, targetDist, arena, threatHeads, threatSnakes, closestRealGap)
	if not ST.activeRound then
		return
	end
	local now = os.clock()
	local dt = math.clamp(now - ST.activeRound.lastStepClock, 0, 0.25)
	ST.activeRound.lastStepClock = now

	local rawSx = me.Size.X
	local ex = F.getMyExactValue(me)
	ST.activeRound.endSizeX = myStableSz
	if rawSx > ST.activeRound.peakSizeX then
		ST.activeRound.peakSizeX = rawSx
	end
	if myStableSz > ST.activeRound.peakStableSizeX then
		ST.activeRound.peakStableSizeX = myStableSz
	end
	if ex then
		ST.activeRound.endVal = ex
		if ex > ST.activeRound.peakVal then
			ST.activeRound.peakVal = ex
		end
	end
	ST.activeRound.lastPos = { x = me.Position.X, z = me.Position.Z }
	if arena then
		ST.activeRound.lastArena = arena
	end

	local st = ST.activeRound.stats
	if ST.mySpeed > st.maxSpeedObserved then
		st.maxSpeedObserved = ST.mySpeed
	end
	if ST.lastFps > 1 and ST.lastFps < st.minFpsObserved then
		st.minFpsObserved = ST.lastFps
	end
	if ST.windowMaxDtMs > st.maxFrameDtMs then
		st.maxFrameDtMs = ST.windowMaxDtMs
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
	if ST.currentStrategyMode == "KING" then
		st.kingSec = st.kingSec + dt
	else
		st.climbSec = st.climbSec + dt
	end

	-- Periodic MERGE_STATE capture & drift detection (every 5.0s)
	if not ST.activeRound.stateSnapshot and type(genv.MERGE_STATE) == "table" then
		ST.activeRound.stateSnapshot = F.snapshotMergeState()
		ST.activeRound.stateRef = genv.MERGE_STATE
	elseif (now - ST.activeRound.lastStateCheckT) >= 5.0 then
		ST.activeRound.lastStateCheckT = now
		local curState = genv.MERGE_STATE
		local curSnap = F.snapshotMergeState()
		ST.activeRound.latestStateSnapshot = curSnap
		if curState ~= ST.activeRound.stateRef then
			ST.activeRound.stateRef = curState
			F.logRoundEvent("state_drift", {
				detached = (curState == nil),
				boost = curSnap and curSnap.boost or nil,
				boosting = curSnap and curSnap.boosting or nil,
			})
		end
	end

	-- Log rank / KING <-> CLIMB strategy transitions
	if ST.currentStrategyMode ~= ST.activeRound.lastLoggedStrat
		or (ST.currentLeaderboardRank ~= ST.activeRound.lastLoggedRank and (now - ST.activeRound.lastRankLogT) >= 1.2)
	then
		F.logRoundEvent("rank_change", {
			fromRank = ST.activeRound.lastLoggedRank,
			toRank = ST.currentLeaderboardRank,
			fromStrat = ST.activeRound.lastLoggedStrat,
			toStrat = ST.currentStrategyMode,
			sz = F.round2(myStableSz),
			val = ex and F.formatShort(ex) or nil,
		})
		ST.activeRound.lastLoggedRank = ST.currentLeaderboardRank
		ST.activeRound.lastLoggedStrat = ST.currentStrategyMode
		ST.activeRound.lastRankLogT = now
	end

	-- Detect target switches, pooled snake kills, and instantaneous pickup collections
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
		if prevPos and (F.flat(pos - prevPos)).Magnitude > 85 then
			return true
		end
		return false
	end

	if target ~= ST.activeRound.prevTargetPart then
		local prevP = ST.activeRound.prevTargetPart
		local prevKind = ST.activeRound.prevTargetKind
		local prevWasPickup = (prevKind == "dice" or prevKind == "gift" or prevKind == "powerup")
		if prevWasPickup and prevP and ST.activeRound.prevTargetBestDist < (myStableSz * 0.5 + 32) then
			if not F.isPickupStillPresent(prevP, ST.activeRound.prevTargetRoot, prevKind) then
				F.recordPickupOutcome(
					true,
					prevKind,
					ST.activeRound.prevTargetLabel,
					ST.activeRound.prevTargetBestDist,
					ST.activeRound.prevTargetDist,
					ST.activeRound.prevTargetY,
					me.Position.Y,
					myStableSz,
					now - ST.activeRound.prevTargetStartT,
					"collected_on_contact"
				)
			end
		elseif ST.activeRound.prevTargetWasSnake and prevP and ST.activeRound.prevTargetDist < 55
			and partWasEatenOrPooled(prevP, ST.activeRound.prevTargetSz, ST.activeRound.prevTargetPos)
		then
			st.estimatedKills = st.estimatedKills + 1
			C.trailBuf = {}
		elseif prevP and ST.activeRound.prevTargetDist < 42
			and partWasEatenOrPooled(prevP, ST.activeRound.prevTargetSz, ST.activeRound.prevTargetPos)
		then
			C.trailBuf = {}
		end

		if target then
			if ST.currentTargetKind == "dice" then
				st.diceLocks = st.diceLocks + 1
			elseif ST.currentTargetKind == "gift" then
				st.giftLocks = st.giftLocks + 1
			elseif ST.currentTargetKind == "powerup" then
				st.powerupLocks = st.powerupLocks + 1
			elseif ST.currentTargetRivalRank >= 2 and ST.currentTargetRivalRank <= 4 then
				st.rivalLocks = st.rivalLocks + 1
			elseif ST.currentTargetIsSnake then
				st.snakeLocks = st.snakeLocks + 1
			else
				st.cubeLocks = st.cubeLocks + 1
			end
		end

		ST.activeRound.prevTargetPart = target
		ST.activeRound.prevTargetRoot = ST.currentTargetRoot
		ST.activeRound.prevTargetWasSnake = ST.currentTargetIsSnake
		ST.activeRound.prevTargetKind = ST.currentTargetKind
		ST.activeRound.prevTargetLabel = ST.currentTargetLabel
		ST.activeRound.prevTargetStartT = now
		ST.activeRound.prevTargetBestDist = targetDist or 1e9
	elseif targetDist and targetDist < ST.activeRound.prevTargetBestDist then
		ST.activeRound.prevTargetBestDist = targetDist
	end

	ST.activeRound.prevTargetDist = targetDist or 1e9
	if target and target.Parent then
		ST.activeRound.prevTargetSz = target.Size.X
		ST.activeRound.prevTargetY = target.Position.Y
		ST.activeRound.prevTargetPos = target.Position
	else
		ST.activeRound.prevTargetSz = 0
		ST.activeRound.prevTargetPos = nil
	end

	-- Near-miss anomaly logging (gap < 40 studs, throttled to max 1 per 2.0s)
	if closestRealGap and closestRealGap < 40 and (now - ST.activeRound.lastNearMissT) >= 2.0 then
		ST.activeRound.lastNearMissT = now
		st.nearMissCount = st.nearMissCount + 1
		local nearestTh = nil
		for _, th in ipairs(threatHeads) do
			if not nearestTh or th.gap < nearestTh.gap then
				nearestTh = th
			end
		end
		F.logRoundEvent("near_miss", {
			gap = F.round1(closestRealGap),
			effGap = nearestTh and F.round1(nearestTh.effGap) or nil,
			mode = modeName,
			spd = F.round1(ST.mySpeed),
			x = F.round1(me.Position.X),
			z = F.round1(me.Position.Z),
			wallMin = arena and F.round1(arena.minWall) or -1,
			localWall = arena and F.round1(arena.minLocalWall) or -1,
			neckGap = ST.lastNeckGap < 900 and F.round1(ST.lastNeckGap) or nil,
		realNeckGap = ST.lastRealNeckGap < 900 and F.round1(ST.lastRealNeckGap) or nil,
			tailGap = ST.lastRealTailGap < 900 and F.round1(ST.lastRealTailGap) or nil,
			safeRays = C.lastRolloutDiag.safe,
			thSz = nearestTh and F.round2(nearestTh.sz) or nil,
			thSpd = nearestTh and F.round1(nearestTh.spd) or nil,
			thCls = nearestTh and F.round1(nearestTh.closing) or nil,
		})
	end

	-- 4 Hz black-box ring buffer (60 frames = last 15 seconds before death)
	if now - ST.activeRound.lastSampleT < 0.25 then
		return
	end
	ST.activeRound.lastSampleT = now

	local sortedTh = {}
	for _, th in ipairs(threatHeads) do
		if th.gap < 360 then
			sortedTh[#sortedTh + 1] = th
		end
	end
	table.sort(sortedTh, function(a, b)
		return a.gap < b.gap
	end)

	-- Top 3 closest threat heads (catches 3-snake surrounds!)
	local topThreats = {}
	for i = 1, math.min(3, #sortedTh) do
		local th = sortedTh[i]
		topThreats[#topThreats + 1] = {
			x = F.round1(th.x),
			z = F.round1(th.z),
			vx = F.round1(th.vx),
			vz = F.round1(th.vz),
			spd = F.round1(th.spd),
			sz = F.round2(th.sz),
			val = th.exact and F.formatShort(th.exact) or nil,
			gap = F.round1(th.gap),
			effGap = F.round1(th.effGap),
			closing = F.round1(th.closing),
		}
	end
	ST.activeRound.lastThreats = topThreats

	-- Closest threat body segment (gap + exact XZ coords when within 160 studs!)
	local minBodyGap = 999
	local minBodyX, minBodyZ = nil, nil
	local mpX, mpZ = me.Position.X, me.Position.Z
	local myHalf = myStableSz * 0.5
	for _, sn in ipairs(threatSnakes) do
		if sn.minGap < minBodyGap then
			minBodyGap = sn.minGap
			for _, b in ipairs(sn.bodySegs) do
				local bg = math.sqrt((mpX - b.x) ^ 2 + (mpZ - b.z) ^ 2) - (myHalf + b.half)
				if bg <= minBodyGap + 4 then
					minBodyX, minBodyZ = b.x, b.z
				end
			end
		end
	end

	local fwdWall = arena and F.wallClearanceLong(
		genv.MERGE_WORLD,
		mpX,
		mpZ,
		ST.currentHeading and ST.currentHeading.X or 1,
		ST.currentHeading and ST.currentHeading.Z or 0,
		myHalf + 1.5,
		260
	) or 260

	local mState = genv.MERGE_STATE
	local dtMaxSample = F.round1(ST.windowMaxDtMs)
	ST.windowMaxDtMs = 0

	local frame = {
		clock = now,
		x = F.round1(mpX),
		z = F.round1(mpZ),
		hx = ST.currentHeading and F.round2(ST.currentHeading.X) or 0,
		hz = ST.currentHeading and F.round2(ST.currentHeading.Z) or 0,
		spd = F.round1(ST.mySpeed),
		sz = F.round2(myStableSz),
		rawSz = F.round2(rawSx),
		val = ex and F.formatShort(ex) or nil,
		mode = modeName,
		strat = ST.currentStrategyMode,
		rank = ST.currentLeaderboardRank,
		boost = wantBoost == true,
		stBoost = mState and (mState.boosting == true) or nil,
		stFuel = mState and type(mState.boost) == "number" and F.round2(mState.boost) or nil,
		fps = F.round1(ST.lastFps),
		dtMax = dtMaxSample,
		escDeg = escDir and math.floor(math.deg(math.atan2(escDir.Z, escDir.X)) + 0.5) or nil,
		bSide = ST.bypassSide ~= 0 and ST.bypassSide or nil,
		wallMin = arena and F.round1(arena.minWall) or -1,
		localWall = arena and F.round1(arena.minLocalWall) or -1,
		fwdWall = F.round1(fwdWall),
		cornerRoom = arena and F.round1(arena.cornerRoom) or -1,
		tKind = ST.currentTargetKind,
		tLbl = ST.currentTargetLabel ~= "" and ST.currentTargetLabel:sub(1, 24) or nil,
		tDist = targetDist and F.round1(targetDist) or nil,
		neckGap = ST.lastNeckGap < 900 and F.round1(ST.lastNeckGap) or nil,
		tailGap = ST.lastRealTailGap < 900 and F.round1(ST.lastRealTailGap) or nil,
		safeRays = (modeName == "EMERGENCY" or modeName == "JUKE-2X" or modeName == "PINCER-EVADE" or modeName == "RING-EVADE" or modeName == "JUKING") and C.lastRolloutDiag.safe or nil,
		wallRays = (modeName == "EMERGENCY" or modeName == "JUKE-2X" or modeName == "PINCER-EVADE" or modeName == "RING-EVADE" or modeName == "JUKING") and C.lastRolloutDiag.wall or nil,
		thRays = (modeName == "EMERGENCY" or modeName == "JUKE-2X" or modeName == "PINCER-EVADE" or modeName == "RING-EVADE" or modeName == "JUKING") and C.lastRolloutDiag.threat or nil,
		bodyGap = minBodyGap < 900 and F.round1(minBodyGap) or nil,
		bodyPos = (minBodyX and minBodyGap < 160) and { x = F.round1(minBodyX), z = F.round1(minBodyZ) } or nil,
		threats = topThreats,
	}

	local rep = ST.activeRound.replay
	rep[#rep + 1] = frame
	if #rep > CONFIG.REPLAY_BUFFER_LEN then
		table.remove(rep, 1)
	end

	-- Real-time live_round.json streaming:
	-- 4 Hz (0.25s) during [USER] control, close Dice/Gift approach, or Evade; 2 Hz (0.50s) during calm cruise/farm!
	if OPT.liveTelemetry then
		local isUsrNow = F.isUserInterveningNow(now)
		local highRes = isUsrNow
			or (ST.currentTargetKind == "dice")
			or (ST.currentTargetKind == "gift" and targetDist and targetDist < 120)
			or (modeName == "EMERGENCY" or modeName == "JUKE-2X" or modeName == "PINCER-EVADE" or modeName == "RING-EVADE")
		local minInterval = highRes and 0.24 or 0.50
		if (now - ST.liveLastTickLogT) >= minInterval then
			ST.liveLastTickLogT = now
			local liveTick = {
				kind = "tick",
				t = F.round2(now - ST.activeRound.startedClock),
				x = frame.x,
				z = frame.z,
				hx = frame.hx,
				hz = frame.hz,
				spd = frame.spd,
				sz = frame.sz,
				val = frame.val,
				mode = frame.mode,
				strat = frame.strat,
				rank = frame.rank,
				boost = frame.boost,
				stBoost = frame.stBoost,
				fps = frame.fps,
				dtMax = frame.dtMax,
				escDeg = frame.escDeg,
				bSide = frame.bSide,
				wallMin = frame.wallMin,
				localWall = frame.localWall,
				tKind = frame.tKind,
				tLbl = frame.tLbl,
				tDist = frame.tDist,
				bodyGap = frame.bodyGap,
				touchCam = ((not isUsrNow) and ST.lastUserInputT > 0 and (now - ST.lastUserInputT) <= 0.6) and true or nil,
				threats = #topThreats > 0 and topThreats or nil,
			}
			-- Also attach nearest active Dice/Gift distance so we can diagnose any manual Dice/Gift takeover!
			if #C.pickupCache.dice > 0 then
				local nd, ndL = 1e9, nil
				for _, pk in ipairs(C.pickupCache.dice) do
					local dd = math.sqrt((pk.x - mpX) ^ 2 + (pk.z - mpZ) ^ 2)
					if dd < nd then nd, ndL = dd, pk.label end
				end
				liveTick.nearDiceD = F.round1(nd)
				liveTick.nearDiceLbl = ndL
			end
			if #C.pickupCache.gifts > 0 then
				local ng, ngR = 1e9, 0
				for _, pk in ipairs(C.pickupCache.gifts) do
					local dd = math.sqrt((pk.x - mpX) ^ 2 + (pk.z - mpZ) ^ 2)
					if (pk.rarity or 0) > ngR or ((pk.rarity or 0) == ngR and dd < ng) then
						ng, ngR = dd, pk.rarity or 0
					end
				end
				liveTick.nearGiftD = F.round1(ng)
				liveTick.nearGiftR = ngR
			end
			F.appendLiveLine(liveTick, false, nil, false)
		end
	end
end

function F.finalizeAndSaveRound(reason, forceImmediate)
	if not ST.activeRound then
		return nil
	end
	local r = ST.activeRound
	ST.activeRound = nil

	local endClock = os.clock()
	local duration = endClock - r.startedClock
	if not forceImmediate and duration < 3 then
		return nil
	end

	local killerName = nil
	if reason == "killed" and not forceImmediate then
		for _ = 1, 5 do
			killerName = F.readKillerNameFromUI()
			if killerName then
				break
			end
			task.wait(0.1)
		end
	else
		killerName = F.readKillerNameFromUI()
	end

	local killerThreat = r.lastThreats and r.lastThreats[1] or nil
	local endLvl = F.getCurrentLevelNum()

	local replayOut = {}
	for _, fr in ipairs(r.replay) do
		local copy = {}
		for k, v in pairs(fr) do
			if k ~= "clock" then
				copy[k] = v
			end
		end
		copy.t = F.round2(fr.clock - endClock)
		replayOut[#replayOut + 1] = copy
	end

	local arenaSnap = nil
	if C.trueBounds.valid then
		arenaSnap = {
			minX = F.round1(C.trueBounds.minX),
			maxX = F.round1(C.trueBounds.maxX),
			minZ = F.round1(C.trueBounds.minZ),
			maxZ = F.round1(C.trueBounds.maxZ),
		}
	end

	local st = r.stats
	local store = F.loadStoredLogStore()
	local nextId = (#store.rounds > 0 and (store.rounds[#store.rounds].roundId or #store.rounds) or 0) + 1

	local record = {
		roundId = nextId,
		scriptVersion = CONFIG.SCRIPT_VERSION,
		startedAt = r.startedIso,
		endedAt = os.date("!%Y-%m-%dT%H:%M:%SZ"),
		durationSec = F.round1(duration),
		startSizeX = F.round2(r.startSizeX),
		peakSizeX = F.round2(r.peakSizeX),
		peakStableSizeX = F.round2(r.peakStableSizeX),
		endSizeX = F.round2(r.endSizeX),
		peakVal = r.peakVal > 0 and r.peakVal or nil,
		peakValText = r.peakVal > 0 and F.formatShort(r.peakVal) or ("sz " .. F.round2(r.peakStableSizeX)),
		startLevel = r.startLevel,
		endLevel = endLvl,
		death = {
			reason = reason or "ended",
			killerName = killerName,
			killerSizeX = killerThreat and killerThreat.sz or nil,
			killerValText = killerThreat and killerThreat.val or nil,
			killerGapLastFrame = killerThreat and killerThreat.gap or nil,
			killerSpeedLastFrame = killerThreat and killerThreat.spd or nil,
			pos = { x = F.round1(r.lastPos.x), z = F.round1(r.lastPos.z) },
			outerWallDist = r.lastArena and F.round1(r.lastArena.minWall) or nil,
			localWallDist = r.lastArena and F.round1(r.lastArena.minLocalWall) or nil,
			cornerRoom = r.lastArena and F.round1(r.lastArena.cornerRoom) or nil,
			arenaBounds = arenaSnap,
		},
		settings = {
			smartAutoPlay = OPT.godFarm,
			targetDice = OPT.targetDice,
			targetPowerups = OPT.targetPowerups,
			targetGifts = OPT.targetGifts,
			smartLeaderboardStrategy = OPT.smartLeaderboardStrategy,
			powerupRadius = OPT.powerupRadius,
			huntSnakes = OPT.huntSnakes,
			snipeBigTails = OPT.snipeBigTails,
			alwaysBoostSmart = OPT.alwaysBoostSmart,
			smartTurnBrake = OPT.smartTurnBrake,
			antiCornerRing = OPT.antiCornerRing,
			avoidCornerTraps = OPT.avoidCornerTraps,
			snakeAggression = OPT.snakeAggression,
			sizePriority = OPT.sizePriority,
			fleeRadius = OPT.fleeRadius,
			scanRadius = OPT.scanRadius,
		},
		stats = {
			huntingSec = F.round1(st.huntingSec),
			farmingSec = F.round1(st.farmingSec),
			ringEvadeSec = F.round1(st.ringEvadeSec),
			emergencySec = F.round1(st.emergencySec),
			turningSec = F.round1(st.turningSec),
			cruisingSec = F.round1(st.cruisingSec),
			antiCircleSec = F.round1(st.antiCircleSec),
			antiCircleCount = st.antiCircleCount,
			stalledDrops = st.stalledDrops,
			estimatedKills = st.estimatedKills,
			diceSec = F.round1(st.diceSec),
			giftSec = F.round1(st.giftSec),
			powerupSec = F.round1(st.powerupSec),
			kingSec = F.round1(st.kingSec),
			climbSec = F.round1(st.climbSec),
			diceLocks = st.diceLocks,
			giftLocks = st.giftLocks,
			powerupLocks = st.powerupLocks,
			rivalLocks = st.rivalLocks,
			pickupsCollected = st.pickupsCollected,
			pickupsMissed = st.pickupsMissed,
			diceCollected = st.diceCollected,
			diceMissed = st.diceMissed,
			giftsCollected = st.giftsCollected,
			giftsMissed = st.giftsMissed,
			orbsCollected = st.orbsCollected,
			orbsMissed = st.orbsMissed,
			nearMissCount = st.nearMissCount,
			luaErrorCount = st.luaErrorCount,
			finalRank = ST.currentLeaderboardRank,
			snakeLocks = st.snakeLocks,
			cubeLocks = st.cubeLocks,
			maxSpeedObserved = F.round1(st.maxSpeedObserved),
			maxThreatSpeedObserved = F.round1(st.maxThreatSpeedObserved),
			minFpsObserved = st.minFpsObserved < 900 and F.round1(st.minFpsObserved) or nil,
			maxFrameDtMs = F.round1(st.maxFrameDtMs),
			exactValueRatio = F.round2(ST.lastExactRatio),
			eventsDropped = r.eventsDropped > 0 and r.eventsDropped or nil,
		},
		stateSnapshot = r.stateSnapshot,
		latestStateSnapshot = r.latestStateSnapshot,
		errors = #r.errors > 0 and r.errors or nil,
		events = r.events,
		discoveredPickups = C.discoveredPickupsList,
		deathReplay = replayOut,
	}

	F.appendLiveLine({
		kind = "round_end",
		reason = reason or "ended",
		durationSec = record.durationSec,
		peakVal = record.peakValText,
		killer = killerName,
		rank = ST.currentLeaderboardRank,
		diceCol = st.diceCollected,
		diceMiss = st.diceMissed,
		giftCol = st.giftsCollected,
		giftMiss = st.giftsMissed,
		errors = st.luaErrorCount,
	}, false, nil, true)
	store.rounds[#store.rounds + 1] = record
	local savedToFile = F.persistLogStore(store)

	F.N(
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
function F.updateSegmentVelocity(p, now)
	local pp = p.Position
	local px, pz = pp.X, pp.Z
	local prev = C.segVelCache[p]
	if not prev then
		C.segVelCache[p] = { x = px, z = pz, vx = 0, vz = 0, t = now, samples = 1 }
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

	C.segVelCache[p] = { x = px, z = pz, vx = vx, vz = vz, t = now, samples = samples }
	if samples < 2 then
		return px, pz, 0, 0
	end
	return px, pz, vx, vz
end

function F.getMyNeckSegments(me)
	local neck = {}
	local allTail = {}
	local snakeModel = me and me.Parent
	if not snakeModel then
		return neck, allTail, 1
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
	for i = 1, #others do
		local p = others[i]
		local entry = { x = p.Position.X, z = p.Position.Z, half = p.Size.X * 0.5 }
		allTail[#allTail + 1] = entry
		if i <= 2 then
			neck[#neck + 1] = entry
		end
	end
	return neck, allTail, #others + 1
end

-- =========================================================
-- FIX #2 & #3: MERGE-POP IMMUNE & LATENCY-AWARE SNAKE CLASSIFIER
-- =========================================================
function F.analyzeSnakes(me, myStableSz)
	local v = F.view()
	if not v then
		ST.isFleeingState = false
		ST.lastFleeDir = nil
		ST.orbitSign = 0
		ST.jukeSide = 0
		ST.jukeUntil = 0
		return {}, {}, {}, false, 1e9, 0
	end

	local now = os.clock()
	local mp = me.Position
	local mpX, mpZ = mp.X, mp.Z
	-- Always use our STABLE (non-popped) size when deciding who can kill us!
	local mySize = myStableSz or F.getStableSizeX(me, now)
	local myHalf = mySize * 0.5
	local myExact = F.getMyExactValue(me)
	local myNeck, myAllTail, mySegCount = F.getMyNeckSegments(me)

	-- Scale flee radius proportionally when tiny (sz 4..10) so small snakes aren't paralyzed across 1/4 of the map!
	local smallScale = math.clamp(0.58 + math.max(0, mySize - 4.0) * 0.07, 0.58, 1.0)
	local megaScale = math.max(0, mySize - 8.5) * 3.5
	local effBaseFlee = OPT.fleeRadius * smallScale + megaScale
	local hardMaxTriggerGap = effBaseFlee + 110
	local hardMaxConeGap = effBaseFlee + 100

	-- Slight safety margin so merge-pop jitter never misclassifies an equal/bigger snake as prey
	-- When exact value is unavailable on tiny snakes (step = 0.28 studs/tier), require >= 0.14 studs smaller to hunt as prey!
	local threatSizeFloor = mySize * 0.995
	local preySizeCeiling = math.min(mySize * 0.985, mySize - 0.14)

	local threatSnakes = {}
	local threatHeads = {}
	local preySnakes = {}

	local rawDanger = false
	local clearOfDanger = true
	local closestRealGap = 1e9
	local minNeckGapSeen = 999
	local minRealNeckGapSeen = 999
	local minRealTailGapSeen = 999
	local activeThreatCount = 0

	for _, c in ipairs(v:GetChildren()) do
		if c.Name == "Snake" and c ~= me.Parent then
			local headEntry = nil
			local headSize = -1
			local segs = {}

			for _, p in ipairs(c:GetChildren()) do
				if p:IsA("MeshPart") and p.Position.Y > -500 then
					local px, pz, vx, vz = F.updateSegmentVelocity(p, now)
					local pStableSz = F.getStableSizeX(p, now)
					local pSize = p.Size.X
					local pHalf = pSize * 0.5
					local pExact = F.readExactCubeValue(p, false)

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
					if pStableSz > headSize + 0.05 or (math.abs(pStableSz - headSize) <= 0.05 and entry.exact and (not headEntry or not headEntry.exact or entry.exact > headEntry.exact)) then
						headSize = pStableSz
						headEntry = entry
					end
				end
			end

			if headEntry and #segs > 0 then
				if not headEntry.exact then
					headEntry.exact = F.readExactCubeValue(headEntry.part, true)
				end

				-- FIX #3: Key latch on head Part (not recycled Snake model), ONLY refresh from REAL threat size,
				-- and immediately clear if snake respawned small (< 85% of our size)!
				local headKey = headEntry.part
				local latch = C.threatLatchCache[headKey]
				if latch and headEntry.sz < mySize * 0.85 then
					C.threatLatchCache[headKey] = nil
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
					if mySize < 28.2 and seg.sz < 28.2 then
						-- Below the 28.8 physical cap, Size.X is 1-to-1 exact (0.28 studs/tier); never let a smaller snake become a fake threat!
						rawIsThreat = seg.sz >= threatSizeFloor
					elseif myExact and seg.exact then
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
							C.threatLatchCache[headKey] = {
								untilT = now + 0.85,
								threatSize = seg.sz,
								threatExact = seg.exact,
							}
						end

						local dx, dz = mpX - seg.x, mpZ - seg.z
						local dist = math.sqrt(dx * dx + dz * dz)
						local gap = dist - (myHalf + seg.half)

						-- Include server latency lead + predictive lead, with Dash-burst decay (>118 studs/s only lasts ~0.28s, NOT 0.73s!)
						local lead = isHead and (CONFIG.SERVER_LATENCY_LEAD + 0.55) or (CONFIG.SERVER_LATENCY_LEAD + 0.15)
						local projScale = 1.0
						if isHead and seg.spd > 118 then
							local burstT = math.min(lead, 0.28)
							local sustT = math.max(0, lead - burstT)
							local effDist = seg.spd * burstT + 118 * sustT
							projScale = effDist / math.max(seg.spd * lead, 0.01)
						end
						local fx, fz = seg.x + seg.vx * lead * projScale, seg.z + seg.vz * lead * projScale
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
							local isPassiveThreat = (seg.spd < 10) or (closingSpeed < 4)
							local giantBonus = (not isPassiveThreat and sizeRatio > 1.06) and math.min(48, (sizeRatio - 1.0) * 75) or 0
							local speedBonus = (not isPassiveThreat and seg.spd > ST.mySpeed * 1.08) and math.min(45, (seg.spd - ST.mySpeed) * 0.65) or 0
							local closingBonus = math.clamp(closingSpeed * 0.65, 0, 90)
							local triggerGap = effBaseFlee + giantBonus + speedBonus + closingBonus
							if isPassiveThreat then
								-- Stationary/receding threats still keep a clean safety bubble without triggering 160-stud ping-pong loops!
								triggerGap = math.min(triggerGap, 56 + myHalf * 2.2)
							end

							local inForwardCone = false
							if seg.spd > 18 and closingSpeed > 12 and gap <= hardMaxConeGap then
								local endX, endZ = seg.x + seg.vx * 1.50, seg.z + seg.vz * 1.50
								local coneDist, coneT = F.pointToSegDistXZ(seg.x, seg.z, endX, endZ, mpX, mpZ)
								if coneT > 0.02 and coneDist < (myHalf + seg.half + 58) then
									inForwardCone = true
								end
							end

							local neckDanger = false
							if gap <= hardMaxTriggerGap + 85 then
								for _, ns in ipairs(myNeck) do
									local ng1 = math.sqrt((ns.x - seg.x) ^ 2 + (ns.z - seg.z) ^ 2) - (ns.half + seg.half)
									local ng2 = math.sqrt((ns.x - fx) ^ 2 + (ns.z - fz) ^ 2) - (ns.half + seg.half)
									if ng1 < minRealNeckGapSeen then
										minRealNeckGapSeen = ng1
									end
									local ng = math.min(ng1, ng2)
									if ng < minNeckGapSeen then
										minNeckGapSeen = ng
									end
									if gap <= hardMaxTriggerGap and ng < (34 + myHalf * 0.6) then
										neckDanger = true
									end
								end
								-- Check real physical gap to ALL tail cubes (critical for Pre-Combat Bailout before tail is bitten!)
								if gap < minRealTailGapSeen then
									minRealTailGapSeen = gap
								end
								for _, ts in ipairs(myAllTail) do
									local tg = math.sqrt((ts.x - seg.x) ^ 2 + (ts.z - seg.z) ^ 2) - (ts.half + seg.half)
									if tg < minRealTailGapSeen then
										minRealTailGapSeen = tg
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
					if mySize < 28.2 and headSize < 28.2 then
						snakeIsPrey = headSize < preySizeCeiling
					elseif myExact and headEntry.exact then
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
		ST.isFleeingState = false
		ST.lastFleeDir = nil
		ST.orbitSign = 0
		ST.jukeSide = 0
		ST.jukeUntil = 0
		ST.fleeLockUntil = 0
	elseif rawDanger then
		ST.isFleeingState = true
		ST.fleeLockUntil = math.max(ST.fleeLockUntil, now + 0.35)
	elseif ST.isFleeingState and clearOfDanger and now >= ST.fleeLockUntil then
		ST.isFleeingState = false
		ST.lastFleeDir = nil
		ST.orbitSign = 0
		ST.jukeSide = 0
		ST.jukeUntil = 0
	end

	-- Detect if a stronger snake just bit our tail (segment count dropped while a threat head was right on our tail -> Combat Tag active!)
	if ST.prevMySegCount > 0 and mySegCount < ST.prevMySegCount and minRealTailGapSeen <= 26 then
		ST.inCombatUntil = math.max(ST.inCombatUntil, now + 7.5)
		F.logRoundEvent("combat_tag_detected", { prevSegs = ST.prevMySegCount, nowSegs = mySegCount, tailGap = F.round1(minRealTailGapSeen) })
	end
	ST.prevMySegCount = mySegCount

	ST.lastNeckGap = minNeckGapSeen
	ST.lastRealNeckGap = minRealNeckGapSeen
	ST.lastRealTailGap = minRealTailGapSeen
	return threatSnakes, threatHeads, preySnakes, ST.isFleeingState, closestRealGap, activeThreatCount
end

-- =========================================================
-- FIX #1, #2, #4: COLLISION-BREAK ROLLOUT + ANTI-MOUTH GUARDRAIL + 2x-SPEED JUKE
-- =========================================================
function F.pickBestEscapeDirRollout(me, myStableSz, threatSnakes, threatHeads, arena)
	local now = os.clock()
	local w = genv.MERGE_WORLD
	local mp = me.Position
	local mpX, mpZ = mp.X, mp.Z
	local mySize = myStableSz or me.Size.X
	local myHalf = mySize * 0.5 + 1.8
	arena = arena or F.getArenaGeometry(w, mpX, mpZ, myHalf, me)

	local smallScale = math.clamp(0.58 + math.max(0, mySize - 4.0) * 0.07, 0.58, 1.0)
	local megaScale = math.max(0, mySize - 8.5) * 3.5
	local effBaseFlee = OPT.fleeRadius * smallScale + megaScale
	local latLead = CONFIG.SERVER_LATENCY_LEAD

	local simSpeed = math.clamp(ST.mySpeed, 28, 250)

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

	-- Identify fastest closing 2x-speed pursuer (even if other slower threats are nearby!)
	local fastHead = primaryHead
	local fastHeadSpd = 0
	for _, th in ipairs(threatHeads) do
		if th.gap < 155 and th.spd > simSpeed * 1.18 and th.closing > 18 and th.spd > fastHeadSpd then
			fastHeadSpd = th.spd
			fastHead = th
		end
	end

	local macroUX, macroUZ = awayUX, awayUZ
	local isPincer = closeThreatCount >= 2

	-- Dedicated 2x-speed perpendicular juke (NEVER disabled by a pincer — running straight away from a 2x killer is 100% fatal!)
	if fasterPursuerClose and fastHead and fastHead.spd > 15 then
		local kUX, kUZ = fastHead.vx / fastHead.spd, fastHead.vz / fastHead.spd
		local kmX, kmZ = mpX - fastHead.x, mpZ - fastHead.z
		local latOff = kUX * kmZ - kUZ * kmX
		local lx, lz = -kUZ, kUX
		local rxP, rzP = kUZ, -kUX

		-- Commit cleanly to the perpendicular side with MORE wall room (away from outer walls!) for 0.45s
		if ST.jukeSide == 0 or now >= ST.jukeUntil then
			local lClr = F.wallClearanceLong(w, mpX, mpZ, lx, lz, myHalf, 160)
			local rClr = F.wallClearanceLong(w, mpX, mpZ, rxP, rzP, myHalf, 160)
			if math.abs(lClr - rClr) > 45 then
				ST.jukeSide = lClr >= rClr and 1 or -1
			elseif math.abs(latOff) > 12 then
				ST.jukeSide = latOff > 0 and 1 or -1
			else
				local toCX, toCZ = arena.cx - mpX, arena.cz - mpZ
				ST.jukeSide = (lx * toCX + lz * toCZ) >= (rxP * toCX + rzP * toCZ) and 1 or -1
			end
			ST.jukeUntil = now + 0.45
		end

		local px, pz = ST.jukeSide == 1 and lx or rxP, ST.jukeSide == 1 and lz or rzP
		local jx, jz
		if fastHead.gap <= 95 then
			-- Sharp 105-110 deg cut sideways/slightly back past killer's nose (forces 2x killer to overshoot!)
			jx = px * 0.94 - kUX * 0.34
			jz = pz * 0.94 - kUZ * 0.34
		else
			-- Wide 70 deg arc away + sideways to break straight-line pursuit early
			jx = awayUX * 0.35 + px * 0.93
			jz = awayUZ * 0.35 + pz * 0.93
		end
		local jm = math.sqrt(jx * jx + jz * jz)
		if jm > 0.01 then
			macroUX, macroUZ = jx / jm, jz / jm
		end
	elseif OPT.antiCornerRing and (arena.outerWallPressure > 0.15 or (not isPincer and arena.minWall < 260)) then
		local rxC, rzC = mpX - arena.cx, mpZ - arena.cz
		local rLen = math.sqrt(rxC * rxC + rzC * rzC)
		local rOpt = math.min(arena.hx, arena.hz) * 0.54
		if rLen > 28 then
			local rUX, rUZ = rxC / rLen, rzC / rLen
			local ccwX, ccwZ = -rUZ, rUX
			local cwX, cwZ = rUZ, -rUX

			local hx = ST.currentHeading and ST.currentHeading.X or awayUX
			local hz = ST.currentHeading and ST.currentHeading.Z or awayUZ

			local ccwScore = (ccwX * awayUX + ccwZ * awayUZ) + 0.25 * (ccwX * hx + ccwZ * hz)
			local cwScore = (cwX * awayUX + cwZ * awayUZ) + 0.25 * (cwX * hx + cwZ * hz)
			if ST.orbitSign == 1 then
				ccwScore = ccwScore + 0.20
			elseif ST.orbitSign == -1 then
				cwScore = cwScore + 0.20
			end

			local tanX, tanZ
			if ccwScore >= cwScore then
				tanX, tanZ = ccwX, ccwZ
				ST.orbitSign = 1
			else
				tanX, tanZ = cwX, cwZ
				ST.orbitSign = -1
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

	local myAng = ST.currentHeading and math.atan2(ST.currentHeading.Z, ST.currentHeading.X) or math.atan2(macroUZ, macroUX)
	-- Calibrated to actual Merge.io turn rates measured in rounds_2.json (7.7-11.9 rad/s)!
	local myTurnRate = math.clamp(8.2 - math.max(0, mySize - 6.0) * 0.14, 5.5, 8.2)
	local threatTurnRate = 5.5
	local safeGapGate = (fasterPursuerClose and 24 or 34) + math.max(0, mySize - 6.5) * 1.0

	local safeBestScore = -1e18
	local safeBestDir = nil
	local fbBestScore = -1e18
	local fbBestDir = ST.lastFleeDir or ST.currentHeading or RAYS_24[1]
	local diagSafeRays, diagWallRays, diagThreatRays = 0, 0, 0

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
			local diff = F.wrapAngle(targetAng - ca)
			ca = ca + math.clamp(diff, -myTurnRate * dtS, myTurnRate * dtS)
			sx = sx + math.cos(ca) * simSpeed * dtS
			sz = sz + math.sin(ca) * simSpeed * dtS

			local midX, midZ = (prevX + sx) * 0.5, (prevZ + sz) * 0.5
			if F.isPointBlocked(w, midX, midZ, myHalf + 2.5) or F.isPointBlocked(w, sx, sz, myHalf + 2.5) then
				hitWall = true
				timeToImpact = t
				break
			end

			local stepMinGap = 1e9
			for k = 1, thCount do
				local ah = activeHeads[k]
				-- Dash bursts (>118 studs/s) only last ~0.28s; decay back to max sustained 2x speed (118) on later rollout steps!
				local tSpd = (t > 0.28 and ah.spd > 118) and 118 or ah.spd
				local tx, tz, ga = hxArr[k], hzArr[k], haArr[k]
				if tSpd > 8 then
					local desGA = math.atan2(sz - tz, sx - tx)
					local gDiff = F.wrapAngle(desGA - ga)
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

		if hitWall then
			diagWallRays = diagWallRays + 1
		elseif hitThreat then
			diagThreatRays = diagThreatRays + 1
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

			-- Emergency fallback: prefers non-colliding rays -> longest TTI -> max minGap, and strong perpendicular cut vs 2x killers!
			local fbMacroW = fasterPursuerClose and 1450 or 520
			local fbScore = (hitThreat and 0 or 8000)
				+ timeToImpact * 2400
				+ minGap * 120
				+ macroDot * fbMacroW
				+ mouthPen
			if not hitThreat then
				fbScore = fbScore + math.min(endPrimaryGap, 180) * 28 + avgOvershoot * 650
			end
			if ST.lastFleeDir then
				fbScore = fbScore + (rx * ST.lastFleeDir.X + rz * ST.lastFleeDir.Z) * 180
			end
			if fbScore > fbBestScore then
				fbBestScore = fbScore
				fbBestDir = ray
			end

			if (not hitThreat) and minGap >= safeGapGate then
				diagSafeRays = diagSafeRays + 1
				local dwx = math.max(0, arena.hx - math.abs(sx - arena.cx))
				local dwz = math.max(0, arena.hz - math.abs(sz - arena.cz))
				local endMinWall = math.min(dwx, dwz)
				local fwdWall = F.wallClearanceLong(w, sx, sz, math.cos(ca), math.sin(ca), myHalf, 240)
				local flWall = F.wallClearanceLong(w, sx, sz, math.cos(ca + 0.78), math.sin(ca + 0.78), myHalf, 120)
				local frWall = F.wallClearanceLong(w, sx, sz, math.cos(ca - 0.78), math.sin(ca - 0.78), myHalf, 120)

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
				if ST.lastFleeDir then
					score = score + (rx * ST.lastFleeDir.X + rz * ST.lastFleeDir.Z) * 185
				elseif ST.currentHeading then
					score = score + (rx * ST.currentHeading.X + rz * ST.currentHeading.Z) * 50
				end

				if score > safeBestScore then
					safeBestScore = score
					safeBestDir = ray
				end
			end
		end
	end

	C.lastRolloutDiag.safe = diagSafeRays
	C.lastRolloutDiag.wall = diagWallRays
	C.lastRolloutDiag.threat = diagThreatRays
	local chosen = safeBestDir or fbBestDir
	ST.lastFleeDir = chosen
	local tag = (safeBestDir == nil) and "EMERGENCY"
		or (fasterPursuerClose and "JUKE-2X" or (isPincer and "PINCER-EVADE" or (OPT.antiCornerRing and "RING-EVADE" or "JUKING")))
	return chosen, tag
end

-- =========================================================
-- FAST 24-RAY SAFE STEERING FOR NORMAL FARMING / OBSTACLE CURVING
-- =========================================================
function F.pickBestSafeDir(me, myStableSz, preferredDir, threatSnakes, threatHeads)
	local w = genv.MERGE_WORLD
	local mp = me.Position
	local mpX, mpZ = mp.X, mp.Z
	local myHalf = (myStableSz or me.Size.X) * 0.5 + 1.8
	local lookDist = math.max(58, ST.mySpeed * 0.55)

	local bestDir = preferredDir or ST.currentHeading or RAYS_24[1]
	local bestScore = -1e18

	local clearances = {}
	for i = 1, 24 do
		clearances[i] = F.wallClearance(w, mpX, mpZ, RAYS_24[i], myHalf, lookDist)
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

		local speedEst = math.max(ST.mySpeed, 45)
		local d1 = math.min(clearD, speedEst * 0.25, 24)
		local d2 = math.min(clearD, speedEst * 0.60, 48)
		local s1x, s1z = mpX + ray.X * d1, mpZ + ray.Z * d1
		local s2x, s2z = mpX + ray.X * d2, mpZ + ray.Z * d2

		for _, th in ipairs(threatHeads) do
			if th.gap < OPT.fleeRadius + 150 then
				local h1x, h1z = th.x + th.vx * 0.25, th.z + th.vz * 0.25
				local h2x, h2z = th.x + th.vx * 0.60, th.z + th.vz * 0.60
				local gNow = math.sqrt((s1x - th.x) ^ 2 + (s1z - th.z) ^ 2) - (myHalf + th.half)
				local gT1 = math.sqrt((s1x - h1x) ^ 2 + (s1z - h1z) ^ 2) - (myHalf + th.half)
				local gT2 = math.sqrt((s2x - h2x) ^ 2 + (s2z - h2z) ^ 2) - (myHalf + th.half)
				local minHeadGap = math.min(gNow, gT1, gT2)

				score = score + math.min(minHeadGap, 160) * 7
				if minHeadGap < OPT.fleeRadius + 25 then
					score = score - (OPT.fleeRadius + 25 - minHeadGap) * 16
				end
			end
		end

		for _, sn in ipairs(threatSnakes) do
			if sn.minGap < OPT.fleeRadius + 90 and #sn.bodySegs > 0 then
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

		if ST.currentHeading then
			score = score + (ray.X * ST.currentHeading.X + ray.Z * ST.currentHeading.Z) * 45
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
function F.pointInThreatZone(x, z, myHalf, extraMargin, threatSnakes, threatHeads)
	for _, th in ipairs(threatHeads) do
		local margin = (th.triggerGap or OPT.fleeRadius) + th.half + extraMargin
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
			local coneD, coneT = F.pointToSegDistXZ(th.x, th.z, endX, endZ, x, z)
			if coneT > 0.02 and coneD < (myHalf + th.half + 52 + extraMargin * 0.4) then
				return true
			end
		end
	end
	for _, sn in ipairs(threatSnakes) do
		if sn.minGap < OPT.fleeRadius + 175 then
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

function F.isTargetCornerTrap(x, z, arena, threatHeads)
	if not OPT.avoidCornerTraps or not arena or #threatHeads == 0 then
		return false
	end
	local dwx = math.max(0, arena.hx - math.abs(x - arena.cx))
	local dwz = math.max(0, arena.hz - math.abs(z - arena.cz))
	local targetMinWall = math.min(dwx, dwz)
	local targetCornerRoom = dwx + dwz
	if targetMinWall >= 95 and targetCornerRoom >= 220 then
		return false
	end
	local targetDistCenter = math.sqrt((x - arena.cx) ^ 2 + (z - arena.cz) ^ 2)
	for _, th in ipairs(threatHeads) do
		-- Only reject corner targets when a threat is ACTUALLY near the target & active (not an AFK snake 240 studs away!)
		local distThToTarget = math.sqrt((x - th.x) ^ 2 + (z - th.z) ^ 2)
		local activeNear = (th.spd >= 12 and distThToTarget < 175 and th.gap < 215)
			or (distThToTarget < 115 and th.gap < 175)
		if activeNear then
			local thDistCenter = math.sqrt((th.x - arena.cx) ^ 2 + (th.z - arena.cz) ^ 2)
			if thDistCenter < targetDistCenter + 20 then
				return true
			end
		end
	end
	return false
end

function F.segmentBlockedByThreat(mpX, mpZ, tx, tz, myHalf, threatSnakes, threatHeads)
	for _, th in ipairs(threatHeads) do
		if th.gap < OPT.fleeRadius + 200 then
			local margin = 48 + myHalf + th.half
			local d1, t1 = F.pointToSegDistXZ(mpX, mpZ, tx, tz, th.x, th.z)
			if t1 > 0.03 and d1 < margin then
				return true
			end
			local d2, t2 = F.pointToSegDistXZ(mpX, mpZ, tx, tz, th.fx, th.fz)
			if t2 > 0.03 and d2 < margin then
				return true
			end
			if th.spd > 20 then
				local mx, mz = th.x + th.vx * 0.9, th.z + th.vz * 0.9
				local d3, t3 = F.pointToSegDistXZ(mpX, mpZ, tx, tz, mx, mz)
				if t3 > 0.03 and d3 < margin + 14 then
					return true
				end
			end
		end
	end
	for _, sn in ipairs(threatSnakes) do
		if sn.minGap < OPT.fleeRadius + 140 then
			for _, b in ipairs(sn.bodySegs) do
				local margin = 34 + myHalf + b.half
				local db, tb = F.pointToSegDistXZ(mpX, mpZ, tx, tz, b.x, b.z)
				if tb > 0.03 and db < margin then
					return true
				end
			end
		end
	end
	return false
end

function F.computeInterceptXZ(w, mpX, mpZ, myHalf, sx, sz, vx, vz, dist)
	local tSpd = math.sqrt(vx * vx + vz * vz)
	if tSpd < 3 then
		return sx, sz
	end
	local speed = math.max(ST.mySpeed, 38)
	-- ALWAYS lead by at least server latency + punch-through (0.28s) so tiny snakes slice IN FRONT OF the enemy's real server head
	-- instead of tailgating 6-8 studs behind their client mesh and leaving their head alive!
	local minPunchLead = CONFIG.SERVER_LATENCY_LEAD + 0.12
	local travelLead = (dist / speed) * 0.65
	local maxLead = math.clamp(minPunchLead + travelLead * 0.55, minPunchLead, 0.62)
	-- Cap physical lead offset to 38 studs max (and at least 8 studs ahead when right on top of a moving head!)
	local leadDist = math.clamp(tSpd * maxLead, dist < 24 and 8.5 or 4.0, 38.0)
	local ux, uz = vx / tSpd, vz / tSpd

	if not w then
		return sx + ux * leadDist, sz + uz * leadDist
	end
	for _, frac in ipairs({ 1.0, 0.65, 0.35, 0.0 }) do
		local ld = leadDist * frac
		local ix = sx + ux * ld
		local iz = sz + uz * ld
		if not F.isPointBlocked(w, ix, iz, myHalf) and (dist < 22 or not F.isSegmentBlockedByWall(w, mpX, mpZ, ix, iz, myHalf, myHalf * 0.5)) then
			return ix, iz
		end
	end
	return sx, sz
end

-- =========================================================
-- FAST-GROWTH TARGETER (Corner-Safe + Anti-Hopping + Loot Vacuum)
-- =========================================================
function F.scanTargets(me, myStableSz, radius, safe, threatSnakes, threatHeads, preySnakes, arena, isKingMode, myRank)
	local v = F.view()
	if not v then
		ST.currentTargetKind = "none"
		ST.currentTargetRoot = nil
		ST.currentTargetRivalRank = 0
		return nil, nil, false, false, "Target: no view"
	end

	local now = os.clock()
	local w = genv.MERGE_WORLD
	local mp = me.Position
	local mpX, mpZ, mpY = mp.X, mp.Z, mp.Y
	local mySize = myStableSz or me.Size.X
	local myHalf = mySize * 0.5 + 1.4
	local myExact = F.getMyExactValue(me)
	local maxEdibleCubeSize = mySize * 1.001
	local stratTag = isKingMode and "[KING #1]" or (myRank and myRank > 0 and ("[CLIMB #" .. myRank .. "]") or "[CLIMB]")
	arena = arena or ((safe and #threatHeads > 0) and F.getArenaGeometry(w, mpX, mpZ, myHalf, me) or nil)

	local diceList, giftList, powerupList = {}, {}, {}
	if OPT.targetDice or OPT.targetGifts or OPT.targetPowerups then
		diceList, giftList, powerupList = F.scanWorldPickups(me)
	end

	-- =========================================================
	-- PRIORITY #1: FREE WHITE DICE (DiceNormal) + SMART KILL-BEFORE-DICE MULTIPLIER COMBO!
	-- If a huge edible prey snake (>= 20% of our value) is right in front of us (< 85 studs)
	-- AND no other snake can steal the Dice first, finish the kill first so the Dice multiplies the bonus mass!
	-- =========================================================
	if OPT.targetDice and #diceList > 0 then
		local bestDice, bestDiceD = nil, 1e9
		for _, pk in ipairs(diceList) do
			local banUntil = C.unreachableTargets[pk.part] or C.unreachableTargets[pk.root]
			if not (banUntil and now < banUntil) then
				local d = math.sqrt((pk.x - mpX) ^ 2 + (pk.z - mpZ) ^ 2)
				local guarded = safe and #threatHeads > 0 and F.pointInThreatZone(pk.x, pk.z, myHalf, 4, threatSnakes, threatHeads)
				if not guarded and d < bestDiceD then
					bestDice = pk
					bestDiceD = d
				end
			end
		end
		if bestDice then
			if OPT.killBeforeDice and OPT.huntSnakes and preySnakes and bestDiceD > 26 then
				local diceKey = bestDice.root or bestDice.part
				local comboStart = C.diceKillStartedAt[diceKey]
				if not comboStart or (now - comboStart) < 2.8 then
					-- Check if ANY other snake is close enough to steal this Dice before we finish a quick kill
					local diceContested = false
					for _, th in ipairs(threatHeads) do
						local td = math.sqrt((th.x - bestDice.x) ^ 2 + (th.z - bestDice.z) ^ 2)
						if td < bestDiceD + 85 then
							diceContested = true
							break
						end
					end

					if not diceContested then
						local bestComboPrey, bestComboScore = nil, -1
						for _, sn in ipairs(preySnakes) do
							if sn.fullPrey then
								local headSeg = nil
								for _, seg in ipairs(sn.segs) do
									if seg.part == sn.head then headSeg = seg; break end
								end
								if headSeg then
									local dToDice = math.sqrt((headSeg.x - bestDice.x) ^ 2 + (headSeg.z - bestDice.z) ^ 2)
									local dToMe = math.sqrt((headSeg.x - mpX) ^ 2 + (headSeg.z - mpZ) ^ 2)
									-- Is this a high-value kill worth multiplying with the Dice?
									local bigYield = false
									if myExact and sn.headExact then
										bigYield = (sn.headExact >= myExact * 0.18) or (sn.rivalRank == 2 and sn.headExact >= myExact * 0.08)
									else
										bigYield = (sn.headSize >= mySize * 0.78)
									end
									-- Check if some *other* rival is contesting the Dice
									if not bigYield and dToDice < bestDiceD + 65 then
										diceContested = true
										break
									end
									if bigYield and dToMe <= 85 and (dToDice <= bestDiceD + 100 or dToMe <= 52) then
										local banUntil = C.unreachableTargets[headSeg.part] or C.unreachableTargets[sn.model]
										if not (banUntil and now < banUntil) then
											local aimX, aimZ = F.computeInterceptXZ(w, mpX, mpZ, myHalf, headSeg.x, headSeg.z, headSeg.vx, headSeg.vz, dToMe)
											local unsafe = safe and #threatHeads > 0 and F.pointInThreatZone(aimX, aimZ, myHalf, 8, threatSnakes, threatHeads)
											if not unsafe and not (w and F.isSegmentBlockedByWall(w, mpX, mpZ, aimX, aimZ, myHalf, myHalf * 0.5)) then
												local sc = (sn.headExact or (2 ^ headSeg.sz)) / (dToMe + 12)
												if sc > bestComboScore then
													bestComboScore = sc
													bestComboPrey = {
														part = headSeg.part,
														root = sn.model,
														aimX = aimX,
														aimZ = aimZ,
														d = dToMe,
														sz = headSeg.sz,
														exact = sn.headExact,
														rank = sn.rivalRank or 2,
													}
												end
											end
										end
									end
								end
							end
						end

						if bestComboPrey and not diceContested then
							if not comboStart then
								C.diceKillStartedAt[diceKey] = now
							end
							ST.currentTarget = bestComboPrey.part
							ST.currentTargetRoot = bestComboPrey.root
							ST.currentTargetIsSnake = true
							ST.currentTargetKind = "snake_head"
							ST.currentTargetLabel = "KillBeforeDice"
							ST.currentTargetRivalRank = bestComboPrey.rank
							local vStr = bestComboPrey.exact and F.formatShort(bestComboPrey.exact) or ("sz " .. ("%.1f"):format(bestComboPrey.sz))
							local lbl = ("%s KILL->DICE: %s (d=%d, dice=%d)"):format(stratTag, vStr, math.floor(bestComboPrey.d), math.floor(bestDiceD))
							return bestComboPrey.part, Vector3.new(bestComboPrey.aimX, mpY, bestComboPrey.aimZ), true, true, lbl
						end
					end
				end
			end

			ST.currentTarget = bestDice.part
			ST.currentTargetRoot = bestDice.root
			ST.currentTargetIsSnake = false
			ST.currentTargetKind = "dice"
			ST.currentTargetLabel = bestDice.label
			ST.currentTargetRivalRank = 0
			local lbl = ("%s DICE [P1]: %s (d=%d)"):format(stratTag, bestDice.label, math.floor(bestDiceD))
			return bestDice.part, Vector3.new(bestDice.x, mpY, bestDice.z), true, false, lbl
		end
	end

	-- =========================================================
	-- PRIORITY #2: SMALL GIFTS — Strictly Rarest -> Least Rarest!
	-- =========================================================
	if OPT.targetGifts and #giftList > 0 then
		local bestGift = nil
		local bestRarity = -1
		local bestGiftD = 1e9
		for _, pk in ipairs(giftList) do
			local banUntil = C.unreachableTargets[pk.part] or C.unreachableTargets[pk.root]
			if not (banUntil and now < banUntil) then
				local d = math.sqrt((pk.x - mpX) ^ 2 + (pk.z - mpZ) ^ 2)
				if d <= OPT.giftRadius then
					local isActiveGift = (pk.part == ST.currentTarget)
					local unsafe = safe
						and #threatHeads > 0
						and (
							F.pointInThreatZone(pk.x, pk.z, myHalf, isActiveGift and 0 or 8, threatSnakes, threatHeads)
							or (not isActiveGift and F.isTargetCornerTrap(pk.x, pk.z, arena, threatHeads))
							or (not isActiveGift and F.segmentBlockedByThreat(mpX, mpZ, pk.x, pk.z, myHalf, threatSnakes, threatHeads))
						)
					if not unsafe then
						local r = pk.rarity or 2
						-- Small hysteresis only within the SAME rarity tier (so a rarer gift ALWAYS wins!)
						local effD = (pk.part == ST.currentTarget) and (d * 0.80) or d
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
			ST.currentTarget = bestGift.part
			ST.currentTargetRoot = bestGift.root
			ST.currentTargetIsSnake = false
			ST.currentTargetKind = "gift"
			ST.currentTargetLabel = bestGift.label
			ST.currentTargetRivalRank = 0
			local lbl = ("%s GIFT [P2 %s]: %s (d=%d)"):format(stratTag, bestGift.rarityName or "?", bestGift.label, math.floor(realD))
			return bestGift.part, Vector3.new(bestGift.x, mpY, bestGift.z), true, false, lbl
		end
	end

	-- Determine whether tiny floor cubes are now worthless (once >= 1M / size >= 9.0 / #1 KING)
	local megaLateGame = OPT.smartSkipWeakCubes and (
		isKingMode
		or (myExact and myExact >= 1e6)
		or (mySize >= 9.0)
	)

	-- =========================================================
	-- FULL-MAP RIVAL HUNTING: WORKS FOR BOTH #1 KING AND #2/#3/#4 CONTENDERS!
	-- (#1 hunts #2/#3/#4; #2 hunts #3/#4/#5 while staying strictly clear of #1's threat zone!)
	-- =========================================================
	local rivalHuntEnabled = OPT.smartLeaderboardStrategy and OPT.huntSnakes and preySnakes and (
		isKingMode
		or (myRank and myRank <= 4)
		or (myExact and myExact >= 1e6)
		or (mySize >= 9.0)
	)

	if rivalHuntEnabled then
		-- 1. Only scoop GENUINE giant kill-loot cubes right beside us (within 3 tiers of our head & >= myExact/8)!
		local lootCube, lootScore = nil, -1
		for _, c in ipairs(v:GetChildren()) do
			if c.Name == "Cube" and c:IsA("BasePart") then
				local banUntil = C.unreachableTargets[c]
				if not (banUntil and now < banUntil) then
					local cp = c.Position
					if cp.Y > -500 and cp.Y <= mpY + 18 and c.Size.X <= maxEdibleCubeSize then
						local d = math.sqrt((cp.X - mpX) ^ 2 + (cp.Z - mpZ) ^ 2)
						if d < 95 then
							local cEx = F.readExactCubeValue(c, false)
							local highValLoot = false
							if mySize < 28.2 then
								-- Physical size check guarantees tiny 2/16/256 floor cubes NEVER trigger GiantLoot!
								highValLoot = (c.Size.X >= mySize - 0.85) and (not (myExact and cEx) or cEx >= myExact / 8)
							elseif myExact and cEx then
								highValLoot = (c.Size.X >= 27.5) and (cEx >= myExact / 8)
							end
							local unsafeLoot = safe and #threatHeads > 0 and F.pointInThreatZone(cp.X, cp.Z, myHalf, 10, threatSnakes, threatHeads)
							if highValLoot and not unsafeLoot and not (w and F.isSegmentBlockedByWall(w, mpX, mpZ, cp.X, cp.Z, myHalf, c.Size.X * 0.25)) then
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
			ST.currentTarget = lootCube
			ST.currentTargetRoot = nil
			ST.currentTargetIsSnake = false
			ST.currentTargetKind = "cube"
			ST.currentTargetLabel = "GiantLoot"
			ST.currentTargetRivalRank = 0
			local lEx = F.readExactCubeValue(lootCube, false)
			local lbl = ("%s GIANT LOOT: %s (d=%d)"):format(stratTag, lEx and F.formatShort(lEx) or ("sz " .. ("%.1f"):format(lootCube.Size.X)), math.floor(ld))
			return lootCube, Vector3.new(lcp.X, mpY, lcp.Z), true, false, lbl
		end

		-- 2. Full-map hunt of the strongest safe edible rivals beneath us (#2/#3/#4 when #1; #3/#4/#5 when #2!)
		local maxLiveRivalExact = 0
		local maxLiveRivalSz = 0
		for _, sn in ipairs(preySnakes) do
			if sn.fullPrey then
				local banCheck = C.unreachableTargets[sn.head] or C.unreachableTargets[sn.model]
				if not (banCheck and now < banCheck) then
					if sn.headExact and sn.headExact > maxLiveRivalExact then
						maxLiveRivalExact = sn.headExact
					end
					if sn.headSize > maxLiveRivalSz then
						maxLiveRivalSz = sn.headSize
					end
				end
			end
		end

		local bestRival, bestRivalScore = nil, -1e18
		for _, sn in ipairs(preySnakes) do
			if sn.fullPrey and sn.rivalRank and sn.rivalRank <= 8 then
				-- In non-KING mode (#2/#3), require rival to be genuinely juicy (>= 1/64 of our size or within 6 tiers of our head or top-5 HUD rival!)
				local isJuicyContender = isKingMode
					or (sn.hudMatchedRank ~= nil and sn.hudMatchedRank <= 5)
					or (myExact and sn.headExact and sn.headExact >= myExact / 64)
					or (mySize < 28.2 and sn.headSize >= mySize - 1.75)
				if not isJuicyContender then
					continue
				end

				-- Strictly skip worthless tiny ants (< 5% of the biggest live rival's value) when real contenders exist!
				if maxLiveRivalExact > 0 and sn.headExact and sn.headExact < maxLiveRivalExact * 0.05 then
					continue
				end
				if maxLiveRivalExact > 0 and (not sn.headExact) and sn.headSize < maxLiveRivalSz - 1.2 then
					continue
				end

				local headSeg = nil
				for _, seg in ipairs(sn.segs) do
					if seg.part == sn.head then
						headSeg = seg
						break
					end
				end
				if headSeg then
					local banUntil = C.unreachableTargets[headSeg.part] or C.unreachableTargets[sn.model]
					if not (banUntil and now < banUntil) then
						local dx, dz = headSeg.x - mpX, headSeg.z - mpZ
						local d = math.sqrt(dx * dx + dz * dz)
						if d < 2400 then
							local aimX, aimZ = F.computeInterceptXZ(w, mpX, mpZ, myHalf, headSeg.x, headSeg.z, headSeg.vx, headSeg.vz, d)
							local unsafe = safe and #threatHeads > 0 and (
								F.pointInThreatZone(headSeg.x, headSeg.z, myHalf, 10, threatSnakes, threatHeads)
								or F.pointInThreatZone(aimX, aimZ, myHalf, 10, threatSnakes, threatHeads)
								or F.isTargetCornerTrap(aimX, aimZ, arena, threatHeads)
								or F.segmentBlockedByThreat(mpX, mpZ, aimX, aimZ, myHalf, threatSnakes, threatHeads)
							)
							if not unsafe then
								local rankOffset = math.max(1, sn.rivalRank - (myRank or 1))
								local rankMult
								if rankOffset == 1 then
									rankMult = 6.0 -- Immediate rival right beneath us (#2 when #1, #3 when #2!)
								elseif rankOffset == 2 then
									rankMult = 3.6
								elseif rankOffset == 3 then
									rankMult = 2.0
								else
									rankMult = 1.0
								end
								local valFactor
								if maxLiveRivalExact > 0 and sn.headExact then
									valFactor = (sn.headExact / maxLiveRivalExact) ^ 0.90
								else
									valFactor = 2 ^ math.clamp((headSeg.sz - maxLiveRivalSz) * 1.4, -12, 0)
								end
								local ux = d > 0.01 and (dx / d) or 0
								local uz = d > 0.01 and (dz / d) or 0
								local receding = (headSeg.vx * ux) + (headSeg.vz * uz)
								local chasePen = (d > 160 and receding > 25) and (receding * 1.2) or 0
								local sc = (valFactor * rankMult * 10000) / (d + chasePen + 180)
								if headSeg.part == ST.currentTarget then
									sc = sc * (d < 120 and 1.85 or 1.35)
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
			ST.currentTarget = bestRival.part
			ST.currentTargetRoot = bestRival.root
			ST.currentTargetIsSnake = true
			ST.currentTargetKind = "snake_head"
			ST.currentTargetLabel = "Rival#" .. bestRival.rank
			ST.currentTargetRivalRank = bestRival.rank
			local valStr = bestRival.exact and F.formatShort(bestRival.exact) or ("sz " .. ("%.1f"):format(bestRival.sz))
			local lbl = ("%s HUNT #%d: %s (d=%d)"):format(stratTag, bestRival.rank, valStr, math.floor(bestRival.d))
			return bestRival.part, Vector3.new(bestRival.aimX, mpY, bestRival.aimZ), true, true, lbl
		end
	end

	-- =========================================================
	-- PRIORITY #3: POWERORBS (Shield, Speed, Boost, Magnet — below Dice & Small Gifts)
	-- =========================================================
	if OPT.targetPowerups and #powerupList > 0 then
		local bestPow, bestPowScore = nil, -1e18
		local bestPowD = 1e9
		for _, pk in ipairs(powerupList) do
			local banUntil = C.unreachableTargets[pk.part] or C.unreachableTargets[pk.root]
			if not (banUntil and now < banUntil) then
				local d = math.sqrt((pk.x - mpX) ^ 2 + (pk.z - mpZ) ^ 2)
				if d <= OPT.powerupRadius then
					local unsafe = safe
						and #threatHeads > 0
						and (
							F.pointInThreatZone(pk.x, pk.z, myHalf, 10, threatSnakes, threatHeads)
							or F.isTargetCornerTrap(pk.x, pk.z, arena, threatHeads)
							or F.segmentBlockedByThreat(mpX, mpZ, pk.x, pk.z, myHalf, threatSnakes, threatHeads)
						)
					if not unsafe then
						local low = pk.label:lower()
						local bonus = (low:find("shield") or low:find("speed") or low:find("boost") or low:find("x%d") or low:find("%d+x")) and 1.35 or 1.0
						local sc = (bonus * 1000) / (d + 15)
						if pk.part == ST.currentTarget then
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
			ST.currentTarget = bestPow.part
			ST.currentTargetRoot = bestPow.root
			ST.currentTargetIsSnake = false
			ST.currentTargetKind = "powerup"
			ST.currentTargetLabel = bestPow.label
			ST.currentTargetRivalRank = 0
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
				local banUntil = C.unreachableTargets[c]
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
								F.pointInThreatZone(cp.X, cp.Z, myHalf, 10, threatSnakes, threatHeads)
								or F.isTargetCornerTrap(cp.X, cp.Z, arena, threatHeads)
							)
						if not unsafe then
							local ex = F.readExactCubeValue(c, false)
							local sz = c.Size.X
							if megaLateGame then
								local worthIt = false
								if mySize < 28.2 then
									worthIt = (sz >= mySize - 1.45) and (not (myExact and ex) or ex >= myExact / 32)
								elseif myExact and ex then
									worthIt = (sz >= 27.5) and (ex >= myExact / 32)
								end
								if not worthIt then
									continue
								end
							end
							if ex then
								exactCount = exactCount + 1
							end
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

	if OPT.huntSnakes and preySnakes then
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
					local banUntil = C.unreachableTargets[headSeg.part] or C.unreachableTargets[sn.model]
					if not (banUntil and now < banUntil) then
						local dx, dz = headSeg.x - mpX, headSeg.z - mpZ
						local d = math.sqrt(dx * dx + dz * dz)
						local maxD = highTierPrey and snakeSearchRadius or math.min(radius, 115)
						if d < maxD then
							local aimX, aimZ = F.computeInterceptXZ(w, mpX, mpZ, myHalf, headSeg.x, headSeg.z, headSeg.vx, headSeg.vz, d)
							local unsafe = safe
								and #threatHeads > 0
								and (
									F.pointInThreatZone(headSeg.x, headSeg.z, myHalf, 8, threatSnakes, threatHeads)
									or F.pointInThreatZone(aimX, aimZ, myHalf, 8, threatSnakes, threatHeads)
									or F.isTargetCornerTrap(aimX, aimZ, arena, threatHeads)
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
					local headDistSq = headSeg and ((headSeg.x - mpX)^2 + (headSeg.z - mpZ)^2) or 1e18
					-- Prefer killing the head directly whenever the head is within 90 studs so we finish kills instead of nibbling tails!
					for _, seg in ipairs(sn.segs) do
						if headDistSq > (90 * 90) and seg.part ~= sn.head and seg.sz >= sn.headSize * 0.78 then
							local banUntil = C.unreachableTargets[seg.part]
							if not (banUntil and now < banUntil) then
								local dx, dz = seg.x - mpX, seg.z - mpZ
								local d = math.sqrt(dx * dx + dz * dz)
								if d < 120 then
									local unsafe = safe
										and #threatHeads > 0
										and (
											F.pointInThreatZone(seg.x, seg.z, myHalf, 12, threatSnakes, threatHeads)
											or F.isTargetCornerTrap(seg.x, seg.z, arena, threatHeads)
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
			elseif OPT.snipeBigTails then
				for _, seg in ipairs(sn.segs) do
					if not seg.isThreat and seg.sz < mySize * 0.985 and seg.sz >= mySize * 0.62 then
						local banUntil = C.unreachableTargets[seg.part]
						if not (banUntil and now < banUntil) then
							local dx, dz = seg.x - mpX, seg.z - mpZ
							local d = math.sqrt(dx * dx + dz * dz)
							if d < 200 then
								if not F.pointInThreatZone(seg.x, seg.z, myHalf, 36, threatSnakes, threatHeads)
									and not F.isTargetCornerTrap(seg.x, seg.z, arena, threatHeads)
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

	if #cands == 0 and (not megaLateGame) and radius < 1e8 then
		addFloorCubes(1e9)
	end

	if #cands == 0 then
		ST.currentTarget = nil
		ST.currentTargetRoot = nil
		ST.currentTargetIsSnake = false
		ST.currentTargetKind = "none"
		ST.currentTargetLabel = megaLateGame and "CenterPatrol" or ""
		ST.currentTargetRivalRank = 0
		return nil, nil, false, false, stratTag .. (megaLateGame and " Center Patrol (waiting for Dice/Gifts)" or " Cruising open")
	end

	ST.lastExactRatio = exactCount / math.max(1, #cands)
	local useExact = exactCount >= math.max(1, math.floor(#cands * 0.40))
	local alpha = 0.65 + OPT.sizePriority * 0.08
	local beta = 2.00 + OPT.sizePriority * 0.45
	local highSnakeMult = 1.15 + OPT.snakeAggression * 0.18
	local turnCost = 14 + mySize * 1.4
	local hx = ST.currentHeading and ST.currentHeading.X or 0
	local hz = ST.currentHeading and ST.currentHeading.Z or 0
	local hasHeading = ST.currentHeading ~= nil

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
			wgt = wgt * (1.1 + OPT.snakeAggression * 0.10)
		elseif item.kind == "tail_snipe" then
			wgt = wgt * (1.05 + OPT.snakeAggression * 0.08)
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

	local topK = math.min(#cands, 16)
	local hopK = math.min(topK, 10)
	local corridorLimit = math.min(#cands, 50)
	local sweepWidthBase = mySize * 0.85 + 3.5

	local bestItem = nil
	local bestScore = -1
	local wallSkipped = 0

	for i = 1, topK do
		local A = cands[i]

		if w and F.isSegmentBlockedByWall(w, mpX, mpZ, A.aimX, A.aimZ, myHalf, A.sz * 0.25) then
			wallSkipped = wallSkipped + 1
			continue
		end

		if safe and (#threatHeads > 0 or #threatSnakes > 0) and F.segmentBlockedByThreat(mpX, mpZ, A.aimX, A.aimZ, myHalf, threatSnakes, threatHeads) then
			continue
		end

		local corridorVal = 0
		local clusterVal = 0
		for j = 1, corridorLimit do
			if j ~= i then
				local B = cands[j]
				if B.d < A.d then
					local perp, t = F.pointToSegDistXZ(mpX, mpZ, A.aimX, A.aimZ, B.x, B.z)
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

		-- Fast two-hop lookahead using lightweight midpoint check (eliminates 45-100ms CPU spikes in CLIMB mode!)
		for j = 1, hopK do
			if j ~= i then
				local C = cands[j]
				local dx, dz = C.x - A.aimX, C.z - A.aimZ
				local dAC = math.sqrt(dx * dx + dz * dz)
				if dAC > 0.5 and dAC < 145 then
					local midBlocked = w and F.isPointBlocked(w, (A.aimX + C.x) * 0.5, (A.aimZ + C.z) * 0.5, myHalf)
					if not midBlocked then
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

		if A.part == ST.currentTarget then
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
		ST.currentTarget = nil
		ST.currentTargetRoot = nil
		ST.currentTargetIsSnake = false
		ST.currentTargetKind = "none"
		ST.currentTargetRivalRank = 0
		return nil, nil, false, false, ("%s Cruising (skipped %d wall/threat)"):format(stratTag, wallSkipped)
	end

	local isSnake = bestItem.kind ~= "cube"
	ST.currentTarget = bestItem.part
	ST.currentTargetRoot = bestItem.root
	ST.currentTargetIsSnake = isSnake
	ST.currentTargetKind = bestItem.kind
	ST.currentTargetLabel = bestItem.kind
	ST.currentTargetRivalRank = bestItem.rivalRank or 0

	local targetIsBig = isSnake or ((bestItem.weight >= maxWeight * 0.28) and (bestItem.sz >= mySize * 0.55))
	local valLabel = (useExact and bestItem.exact) and F.formatShort(bestItem.exact) or ("sz " .. ("%.1f"):format(bestItem.sz))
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

C.targetCache = { t = 0 }
function F.cachedTargetScan(me, myStableSz, radius, safe, threatSnakes, threatHeads, preySnakes, arena, isKingMode, myRank)
	local now = os.clock()
	local ttl = ST.currentTargetIsSnake and 0.06 or 0.16
	if
		C.targetCache.me ~= me
		or C.targetCache.safe ~= safe
		or C.targetCache.radius ~= radius
		or C.targetCache.king ~= isKingMode
		or (C.targetCache.part and (
			not C.targetCache.part.Parent
			or (C.unreachableTargets[C.targetCache.part] and now < C.unreachableTargets[C.targetCache.part])
			or (ST.currentTargetRoot and C.unreachableTargets[ST.currentTargetRoot] and now < C.unreachableTargets[ST.currentTargetRoot])
		))
		or now - C.targetCache.t > ttl
	then
		local part, aimPos, big, isSnake, lbl = F.scanTargets(me, myStableSz, radius, safe, threatSnakes, threatHeads, preySnakes, arena, isKingMode, myRank)
		C.targetCache = {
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
	return C.targetCache.part, C.targetCache.aimPos, C.targetCache.big, C.targetCache.isSnake, C.targetCache.lbl
end

-- =========================================================
-- FAST ANTI-CIRCLE & STALLED-CHASE WATCHDOG
-- =========================================================
function F.blacklistTargetAndRoot(target, root, expireClock)
	if target then
		C.unreachableTargets[target] = expireClock
		C.pickupTouchedAt[target] = nil
	end
	if root then
		C.unreachableTargets[root] = expireClock
		C.pickupTouchedAt[root] = nil
	end
	ST.currentTarget = nil
	ST.currentTargetRoot = nil
	ST.currentTargetIsSnake = false
	ST.currentTargetKind = "none"
	ST.currentTargetRivalRank = 0
	ST.lockPart = nil
	ST.lockPickupRoot = nil
	ST.lockTouchStartT = 0
	ST.bypassSide = 0
	C.targetCache.t = 0
	C.pickupCache.t = 0
end

function F.updateCircleAndTargetWatchdog(me, myStableSz, target, isSnake, threatSnakes, threatHeads)
	local now = os.clock()
	local mp = me.Position
	local myHalf = (myStableSz or me.Size.X) * 0.5

	if target and target.Parent then
		local dist = F.flat(target.Position - mp).Magnitude
		local isPickup = (ST.currentTargetKind == "dice" or ST.currentTargetKind == "gift" or ST.currentTargetKind == "powerup")
		local isTopRival = (ST.currentTargetRivalRank >= 2 and ST.currentTargetRivalRank <= 4)

		if target ~= ST.lockPart then
			ST.lockPart = target
			ST.lockIsSnake = isSnake
			ST.lockIsPickup = isPickup
			ST.lockIsTopRival = isTopRival
			ST.lockPickupRoot = ST.currentTargetRoot
			ST.lockPickupKind = ST.currentTargetKind
			ST.lockPickupLabel = ST.currentTargetLabel
			ST.lockPickupY = target.Position.Y
			ST.lockStartT = now
			ST.lockBestDist = dist
			ST.lockLastProgressT = now
			ST.lockTouchStartT = 0
			ST.diceUiWasActiveOnLock = (ST.currentTargetKind == "dice") and F.isDiceRollingUiActive() or false
			-- Clear old trail history when locking a new pickup so a clean U-turn toward a Dice never triggers false anti-circle!
			if isPickup then
				C.trailBuf = {}
			end
		else
			-- =========================================================
			-- v17.0 TRUE BULLSEYE PICKUP VERIFICATION (Fixes premature Dice drops!)
			-- =========================================================
			if ST.lockIsPickup then
				local pHalf = math.min(math.max(target.Size.X, target.Size.Z) * 0.5, 10)
				-- True bullseye center radius (9 studs max so huge Dc snakes NEVER stop steering 18 studs short!)
				local bullseyeDist = math.min(pHalf + 4.5, 9.5)
				local outerDist = math.min(myHalf + pHalf + 4, 24)

				-- 1. ONLY confirm via Dice UI if the popup NEWLY appeared (false -> true) AFTER we got close!
				local diceUiNow = (ST.lockPickupKind == "dice") and F.isDiceRollingUiActive() or false
				if not diceUiNow then
					ST.diceUiWasActiveOnLock = false
				elseif (not ST.diceUiWasActiveOnLock) and ST.lockBestDist <= (outerDist + 10) then
					F.recordPickupOutcome(true, ST.lockPickupKind, ST.lockPickupLabel, ST.lockBestDist, dist, ST.lockPickupY, mp.Y, myStableSz, now - ST.lockStartT, "dice_ui_triggered")
					F.blacklistTargetAndRoot(target, ST.lockPickupRoot, now + 26)
					C.trailBuf = {}
					return true
				end

				-- 2. Latch touch ONLY on true bullseye (<= 9.5 studs) OR after genuinely overshooting closest pass!
				local touchedT = C.pickupTouchedAt[target] or (ST.lockPickupRoot and C.pickupTouchedAt[ST.lockPickupRoot])
				if not touchedT then
					local bullseyeHit = (dist <= bullseyeDist)
					local passedClosest = (ST.lockBestDist <= outerDist) and (dist > ST.lockBestDist + 7.5)
					if bullseyeHit or passedClosest then
						touchedT = now
						C.pickupTouchedAt[target] = now
						if ST.lockPickupRoot then
							C.pickupTouchedAt[ST.lockPickupRoot] = now
						end
					end
				end

				-- 3. After 0.30s post-bullseye confirm, verify whether the pickup ACTUALLY disappeared!
				if touchedT and (now - touchedT) >= 0.30 then
					local stillThere = F.isPickupStillPresent(target, ST.lockPickupRoot, ST.lockPickupKind)
					if not stillThere then
						F.recordPickupOutcome(true, ST.lockPickupKind, ST.lockPickupLabel, ST.lockBestDist, dist, ST.lockPickupY, mp.Y, myStableSz, now - ST.lockStartT, "collected_verified")
						F.blacklistTargetAndRoot(target, ST.lockPickupRoot, now + 24)
					else
						-- Still sitting on floor -> exponential backoff:
						-- 1st miss: short 3.0s retry (handles lag/warmup); 2nd+ miss: 60s ban (un-collectable/ghost Dice!)
						local mKey = ST.lockPickupRoot or target
						local misses = (C.pickupMissCount[mKey] or 0) + 1
						C.pickupMissCount[mKey] = misses
						local banSec = (misses >= 2) and 60.0 or 3.0
						local pAttrs = F.readAttrSummary(ST.lockPickupRoot or target)
						local partAttrs = (ST.lockPickupRoot and target ~= ST.lockPickupRoot) and F.readAttrSummary(target) or nil
						F.recordPickupOutcome(
							false,
							ST.lockPickupKind,
							ST.lockPickupLabel,
							ST.lockBestDist,
							dist,
							target.Position.Y,
							mp.Y,
							myStableSz,
							now - ST.lockStartT,
							misses >= 2 and "uncollectable_blacklisted" or "still_present_after_pass",
							{
								missCount = misses,
								banSec = banSec,
								rootAttrs = pAttrs,
								partAttrs = partAttrs,
								canTouch = target:IsA("BasePart") and target.CanTouch or nil,
							}
						)
						F.blacklistTargetAndRoot(target, ST.lockPickupRoot, now + banSec)
					end
					C.trailBuf = {}
					return true
				end
			end

			-- Dynamic limits based on our actual speed so small 41 studs/s snakes never abort cubes/kills mid-flight!
			local stallLimit = ST.lockIsTopRival and 3.4 or (ST.lockIsPickup and 2.8 or (ST.lockIsSnake and 2.2 or 1.8))
			local speedFactor = math.clamp(55 / math.max(ST.mySpeed, 25), 0.85, 2.2)
			local totalLimit = ST.lockIsTopRival and 14.0
				or (ST.lockIsPickup and (18.0 * speedFactor)
				or (ST.lockIsSnake and (7.5 * speedFactor) or (6.5 * speedFactor)))
			local progEps = (ST.lockIsSnake and dist < 14) and 1.4 or 3.0
			if dist < ST.lockBestDist - progEps then
				ST.lockBestDist = dist
				ST.lockLastProgressT = now
			elseif (now - ST.lockLastProgressT > stallLimit) or (now - ST.lockStartT > totalLimit) then
				local reasonStr = (now - ST.lockLastProgressT > stallLimit) and "no_progress" or "max_lock_timeout"
				if ST.lockIsPickup then
					F.recordPickupOutcome(false, ST.lockPickupKind, ST.lockPickupLabel, ST.lockBestDist, dist, target.Position.Y, mp.Y, myStableSz, now - ST.lockStartT, "stalled_" .. reasonStr)
				else
					F.logRoundEvent("stalled_drop", {
						kind = ST.currentTargetKind,
						dist = F.round1(dist),
						minDist = F.round1(ST.lockBestDist),
						reason = reasonStr,
					})
				end
				local banDur = ST.lockIsPickup and 6 or (ST.lockIsSnake and 5 or 10)
				F.blacklistTargetAndRoot(target, ST.lockPickupRoot, now + banDur)
				if ST.activeRound then
					ST.activeRound.stats.stalledDrops = ST.activeRound.stats.stalledDrops + 1
				end
				return true
			end
		end
	else
		ST.lockPart = nil
		ST.lockPickupRoot = nil
		ST.lockTouchStartT = 0
	end

	-- Tight orbit detector (1.55s window; immediately drops both target & parent model so we never spin!)
	if now - ST.lastTrailT >= 0.15 then
		ST.lastTrailT = now
		C.trailBuf[#C.trailBuf + 1] = { x = mp.X, z = mp.Z, t = now }
		while #C.trailBuf > 0 and (now - C.trailBuf[1].t) > 1.55 do
			table.remove(C.trailBuf, 1)
		end
		if #C.trailBuf >= 7 then
			local pathLen = 0
			for i = 2, #C.trailBuf do
				local dx = C.trailBuf[i].x - C.trailBuf[i - 1].x
				local dz = C.trailBuf[i].z - C.trailBuf[i - 1].z
				pathLen = pathLen + math.sqrt(dx * dx + dz * dz)
			end
			local first, last = C.trailBuf[1], C.trailBuf[#C.trailBuf]
			local netDisp = math.sqrt((last.x - first.x) ^ 2 + (last.z - first.z) ^ 2)
			-- Never abort a pickup chase with anti-circle if we are actively closing distance!
			local activelyClosingPickup = ST.lockIsPickup and (now - ST.lockLastProgressT) < 0.70 and ST.lockBestDist > 22
			if (not activelyClosingPickup) and ((pathLen > 24 and netDisp < 17) or (pathLen < 3.5)) then
				local arena = F.getArenaGeometry(genv.MERGE_WORLD, mp.X, mp.Z, myHalf + 1.8, me)
				local curDist = (target and target.Parent) and F.flat(target.Position - mp).Magnitude or -1
				if ST.lockIsPickup and target and target.Parent then
					F.recordPickupOutcome(false, ST.lockPickupKind, ST.lockPickupLabel, ST.lockBestDist, curDist, target.Position.Y, mp.Y, myStableSz, now - ST.lockStartT, "orbit_aborted")
				end
				F.logRoundEvent("anti_circle", {
					kind = ST.currentTargetKind,
					dist = F.round1(curDist),
					pathLen = F.round1(pathLen),
					netDisp = F.round1(netDisp),
					x = F.round1(mp.X),
					z = F.round1(mp.Z),
					wallMin = F.round1(arena.minWall),
					localWall = F.round1(arena.minLocalWall),
				})
				F.blacklistTargetAndRoot(target, ST.lockPickupRoot or ST.currentTargetRoot, now + (ST.lockIsPickup and 5 or 12))
				C.trailBuf = {}
				if ST.activeRound then
					ST.activeRound.stats.antiCircleCount = ST.activeRound.stats.antiCircleCount + 1
				end
				local openPref = arena.openMag > 1 and Vector3.new(arena.openUX, 0, arena.openUZ) or nil
				ST.antiCircleDir = F.pickBestSafeDir(me, myStableSz, openPref, threatSnakes, threatHeads)
				ST.antiCircleUntil = now + 0.70
				return true
			end
		end
	end

	return false
end

ST.Window = SN:CreateWindow({
	Title = "Merge.io",
	Subtitle = "Custom Build v" .. CONFIG.SCRIPT_VERSION,
	Theme = Blue,
	Size = UDim2.fromOffset(500, 510),
})

ST.alive = true

function F.loop(sec, name, every, fn)
	sec:CreateToggle({
		Name = name,
		Callback = function(on, active)
			while ST.alive and on and active() do
				pcall(fn, active)
				F.wait(function()
					return ST.alive and active()
				end, every)
			end
		end,
	})
end

ST.steerLock = false
ST.boostHeldBySteer = false
ST.lastBoostRefreshT = 0
ST.pendingSave = false

-- Cleanly hold boost without spamming Ctl.press 120 times/sec (refreshes every 0.22s if held)
function F.setBoostState(want, now)
	if want ~= ST.boostHeldBySteer then
		ST.boostHeldBySteer = want
		ST.lastBoostRefreshT = now
		pcall(Ctl.press, "boost", want)
	elseif want and (now - ST.lastBoostRefreshT) >= 0.22 then
		ST.lastBoostRefreshT = now
		pcall(Ctl.press, "boost", true)
	end
end

function F.stepSteer()
	if ST.bailoutKicked then
		return
	end
	local me = F.myCube()
	if not me then
		if OPT.autoLogRounds and ST.activeRound and not ST.pendingSave then
			ST.pendingSave = true
			task.spawn(function()
				pcall(F.finalizeAndSaveRound, "killed", false)
				ST.pendingSave = false
			end)
		end
		ST.prevHeadPos = nil
		ST.prevHeadT = 0
		ST.lockPart = nil
		C.trailBuf = {}
		ST.isFleeingState = false
		ST.lastFleeDir = nil
		ST.orbitSign = 0
		ST.fastPursuerStartT = 0
		ST.relentlessChaseStartT = 0
		ST.prevMySegCount = 0
		ST.wasInLobby = true
		-- Overnight AFK: automatically dismiss popups & walk through the Play portal!
		F.stepLobbyAutoEnter()
		return
	end
	ST.lobbyNearPortalSince = 0
	if ST.wasInLobby then
		ST.wasInLobby = false
		if OPT.autoMinimizeMenu then
			task.delay(0.4, F.minimizeScriptMenu)
		end
	end

	local now = os.clock()
	local mp = me.Position
	local myStableSz = F.getStableSizeX(me, now)
	local myHalf = myStableSz * 0.5 + 1.8

	if OPT.autoLogRounds then
		if not ST.activeRound then
			F.beginNewRound(me)
		elseif ST.activeRound.snakeModel ~= me.Parent then
			local prevRound = ST.activeRound
			ST.activeRound = nil
			F.beginNewRound(me)
			task.spawn(function()
				local savedCur = ST.activeRound
				ST.activeRound = prevRound
				pcall(F.finalizeAndSaveRound, "respawned", true)
				ST.activeRound = savedCur
			end)
		end
	end

	-- FIX #1B: Unfrozen live own-speed & heading tracker (samples cleanly every >= 0.045s!)
	if not ST.prevHeadPos then
		ST.prevHeadPos = mp
		ST.prevHeadT = now
	else
		local dt = now - ST.prevHeadT
		if dt >= 0.045 then
			local delta = F.flat(mp - ST.prevHeadPos)
			local mag = delta.Magnitude
			if mag > 0.25 then
				ST.currentHeading = delta.Unit
			end
			if dt < 0.55 and mag > 0.05 then
				local spd = math.clamp(mag / dt, 15, 260)
				ST.mySpeed = ST.mySpeed * 0.55 + spd * 0.45
			end
			ST.prevHeadPos = mp
			ST.prevHeadT = now
		end
	end

	-- 1. REAL-TIME snake, arena geometry, and #1 Leaderboard strategy evaluation EVERY Heartbeat
	local threatSnakes, threatHeads, preySnakes, inDanger, closestGap, threatCount = F.analyzeSnakes(me, myStableSz)
	local arena = F.getArenaGeometry(genv.MERGE_WORLD, mp.X, mp.Z, myHalf, me)
	local isKingMode, myRank = F.updateLeaderboardStrategy(me, myStableSz, threatHeads, preySnakes)

	-- Track user manual override transitions (turning Smart Auto Play OFF to fix something, then back ON)
	local botWantsSteer = OPT.playOn or OPT.godOn or OPT.auraOn or OPT.godFarm
	if not botWantsSteer then
		if not ST.wasBotPaused then
			ST.wasBotPaused = true
			ST.userOverrideStartT = now
			F.logUserAction("manual_override_start", {
				lastTargetKind = ST.currentTargetKind,
				lastTargetLbl = ST.currentTargetLabel,
				pos = { x = F.round1(mp.X), z = F.round1(mp.Z) },
			})
		end
	elseif ST.wasBotPaused then
		ST.wasBotPaused = false
		if ST.userOverrideStartT > 0 then
			F.logUserAction("manual_override_end", {
				durationSec = F.round1(now - ST.userOverrideStartT),
				pos = { x = F.round1(mp.X), z = F.round1(mp.Z) },
			})
			ST.userOverrideStartT = 0
		end
	end

	local dir = nil
	local wantBoost = OPT.autoBoostOn or OPT.speedOn
	local brakingForTurn = false
	local activeMode = botWantsSteer and "CRUISE" or "MANUAL"
	local activeTarget = nil
	local activeTargetDist = nil

	if (OPT.godOn or OPT.godFarm) and inDanger then
		ST.antiCircleUntil = 0
		-- Pause active target stall watchdog while dodging a predator so Dice/Gifts aren't falsely blacklisted!
		if ST.lockPart then
			ST.lockLastProgressT = now
			ST.lockStartT = ST.lockStartT + 0.02
		end
		local evadeTag
		dir, evadeTag = F.pickBestEscapeDirRollout(me, myStableSz, threatSnakes, threatHeads, arena)
		if OPT.godFarm then
			genv.MERGE_INF = true
			wantBoost = true
		end
		-- Death-proof Emergency Bailout check (instant Server Hop -> LP:Kick fail-safe when doomed!)
		if F.checkEmergencyBailout(me, myStableSz, evadeTag, closestGap, threatHeads) then
			evadeTag = "BAILOUT"
		end
		activeMode = evadeTag
		ST.targetDebugText = ("%s (%d threat%s, gap=%d)"):format(
			activeMode,
			math.max(1, threatCount),
			threatCount == 1 and "" or "s",
			math.floor(closestGap)
		)
	elseif now < ST.antiCircleUntil and ST.antiCircleDir then
		ST.emergencyZeroSafeStartT = 0
		dir = F.pickBestSafeDir(me, myStableSz, ST.antiCircleDir, threatSnakes, threatHeads)
		if OPT.godFarm and OPT.alwaysBoostSmart then
			wantBoost = true
		end
		activeMode = "ANTI-CIRCLE"
		ST.targetDebugText = "Breaking circle (open area)"
	else
		ST.emergencyZeroSafeStartT = 0
		if OPT.godFarm or OPT.playOn then
			F.evaluateServerHunter(me, myStableSz, isKingMode, threatHeads, preySnakes)
		end
		if OPT.playOn or OPT.godFarm then
			local target, aimPos, targetIsBig, isSnake, lbl =
				F.cachedTargetScan(me, myStableSz, OPT.scanRadius, OPT.godFarm, threatSnakes, threatHeads, preySnakes, arena, isKingMode, myRank)
			activeTarget = target
			if F.updateCircleAndTargetWatchdog(me, myStableSz, target, isSnake, threatSnakes, threatHeads) then
				-- Immediately re-scan for next target on this very frame (zero wasted pause after eating an item!)
				local nextTarget, nextAim, _, nextIsSnake, nextLbl =
					F.cachedTargetScan(me, myStableSz, OPT.scanRadius, OPT.godFarm, threatSnakes, threatHeads, preySnakes, arena, isKingMode, myRank)
				if nextTarget and nextTarget.Parent then
					activeTarget = nextTarget
					local np = nextAim or nextTarget.Position
					activeTargetDist = F.flat(nextTarget.Position - mp).Magnitude
					dir = F.steerFastestToPoint(me, myStableSz, nextTarget, np, threatSnakes, threatHeads)
						or F.pickBestSafeDir(me, myStableSz, F.dirTo(mp, np), threatSnakes, threatHeads)
					lbl = nextLbl
					activeMode = nextIsSnake and "HUNT" or (ST.currentTargetKind == "dice" and "DICE" or (ST.currentTargetKind == "gift" and "GIFT" or "CUBE"))
				else
					dir = ST.antiCircleDir or F.pickBestSafeDir(me, myStableSz, ST.currentHeading, threatSnakes, threatHeads)
					lbl = "Switching target"
					activeMode = "ANTI-CIRCLE"
				end
				if OPT.godFarm and OPT.alwaysBoostSmart then
					wantBoost = true
				end
			elseif target and target.Parent then
				local tp = target.Position
				local liveDist = F.flat(tp - mp).Magnitude
				activeTargetDist = liveDist
				local steerPoint = aimPos or tp

				if isSnake then
					local vel = C.segVelCache[target]
					if vel and (vel.samples or 0) >= 2 then
						local ix, iz = F.computeInterceptXZ(genv.MERGE_WORLD, mp.X, mp.Z, myStableSz * 0.5 + 1.4, tp.X, tp.Z, vel.vx, vel.vz, liveDist)
						steerPoint = Vector3.new(ix, mp.Y, iz)
					else
						steerPoint = tp
					end
				end

				local isPickup = (ST.currentTargetKind == "dice" or ST.currentTargetKind == "gift" or ST.currentTargetKind == "powerup")
				local isPriorityPath = isPickup or (ST.currentTargetRivalRank >= 2 and ST.currentTargetRivalRank <= 8)
				local alreadyTouchedPickup = isPickup and (C.pickupTouchedAt[target] ~= nil or (ST.currentTargetRoot and C.pickupTouchedAt[ST.currentTargetRoot] ~= nil))

				if alreadyTouchedPickup and ST.currentHeading then
					-- Drive cleanly straight through after contact for the brief 0.18s confirm (ZERO 180-deg whip-back!)
					dir = ST.currentHeading
				elseif isPriorityPath then
					-- Shortest-tangent direct bypass around internal walls for Dice, Small Gifts, PowerOrbs, and #2/#3/#4 rivals!
					dir = F.steerFastestToPoint(me, myStableSz, target, steerPoint, threatSnakes, threatHeads)
						or F.pickBestSafeDir(me, myStableSz, F.dirTo(mp, steerPoint), threatSnakes, threatHeads)
				else
					local rawDir = F.dirTo(mp, steerPoint)
					if rawDir then
						local w = genv.MERGE_WORLD
						if F.isPointBlocked(w, mp.X + rawDir.X * 16, mp.Z + rawDir.Z * 16, myHalf)
							or F.isPointBlocked(w, mp.X + rawDir.X * 32, mp.Z + rawDir.Z * 32, myHalf)
						then
							dir = F.pickBestSafeDir(me, myStableSz, rawDir, threatSnakes, threatHeads)
						else
							dir = rawDir
						end
					end
				end

				if ST.currentTargetKind == "dice" then
					activeMode = "DICE"
				elseif ST.currentTargetKind == "gift" then
					activeMode = "GIFT"
				elseif ST.currentTargetKind == "powerup" then
					activeMode = "POWERUP"
				else
					activeMode = isSnake and "HUNT" or "CUBE"
				end

				if OPT.godFarm then
					local baseBoost = wantBoost or OPT.alwaysBoostSmart or targetIsBig or isSnake or isPickup
					if baseBoost and OPT.smartTurnBrake and not alreadyTouchedPickup and not OPT.autoBoostOn and not OPT.speedOn and dir and ST.currentHeading then
						local alignDot = ST.currentHeading.X * dir.X + ST.currentHeading.Z * dir.Z
						if isSnake then
							-- NEVER cut boost inside 18 studs of a prey snake! Keep full 41.6+ studs/s punch-through speed to kill their head!
							local snakeBrakeMax = 55 + myStableSz * 1.8
							if liveDist > 18 and liveDist < snakeBrakeMax and alignDot < 0.45 then
								baseBoost = false
								brakingForTurn = true
								activeMode = "TURN"
							end
						else
							local brakeRange = isPickup and (34 + myStableSz * 1.1) or (55 + myStableSz * 2.0)
							local closeRange = isPickup and (20 + myStableSz * 0.7) or (22 + myStableSz * 1.2)
							if (liveDist < brakeRange and alignDot < 0.75) or (liveDist < closeRange and alignDot < 0.85) then
								baseBoost = false
								brakingForTurn = true
								activeMode = "TURN"
							end
						end
					end
					wantBoost = baseBoost
				end
			else
				-- Smart Center Patrol: orbit the central 30% of the arena so every new DiceNormal/Small Gift spawn is close!
				local dxC, dzC = arena.cx - mp.X, arena.cz - mp.Z
				local dCenter = math.sqrt(dxC * dxC + dzC * dzC)
				local patrolR = math.min(arena.hx, arena.hz) * 0.28
				local openPref
				if dCenter > patrolR and dCenter > 10 then
					openPref = Vector3.new(dxC / dCenter, 0, dzC / dCenter)
				elseif dCenter > 8 then
					-- Gentle circular cruise around arena center
					local ux, uz = dxC / dCenter, dzC / dCenter
					local tx, tz = -uz, ux
					local bx, bz = tx * 0.85 + ux * 0.15, tz * 0.85 + uz * 0.15
					local bm = math.sqrt(bx * bx + bz * bz)
					openPref = bm > 0.01 and Vector3.new(bx / bm, 0, bz / bm) or ST.currentHeading
				else
					openPref = ST.currentHeading or RAYS_24[1]
				end
				dir = F.pickBestSafeDir(me, myStableSz, openPref, threatSnakes, threatHeads)
				if OPT.godFarm and OPT.alwaysBoostSmart then
					wantBoost = true
				end
				activeMode = "PATROL"
			end
			ST.targetDebugText = brakingForTurn and (lbl .. " [TURN]") or lbl
		elseif OPT.auraOn then
			local t2, aim2, _, _, lbl2 = F.cachedTargetScan(me, myStableSz, OPT.auraR, false, threatSnakes, threatHeads, preySnakes, arena, false, myRank)
			activeTarget = t2
			if t2 and t2.Parent then
				activeTargetDist = F.flat(t2.Position - mp).Magnitude
				dir = F.pickBestSafeDir(me, myStableSz, F.dirTo(mp, aim2 or t2.Position), threatSnakes, threatHeads)
				activeMode = "CUBE"
			end
			ST.targetDebugText = lbl2
		end
	end

	if OPT.playOn or OPT.godOn or OPT.auraOn or OPT.godFarm then
		if dir then
			ST.steerLock = true
			Ctl.force(dir)
			if OPT.godFarm or OPT.godOn then
				F.tryUseActivePerk(me, myStableSz, activeMode, dir, activeTargetDist, now)
			end
		elseif ST.steerLock then
			ST.steerLock = false
			Ctl.force(nil)
		end

		if OPT.godFarm or OPT.autoBoostOn or OPT.speedOn then
			F.setBoostState(wantBoost, now)
		end
	elseif ST.steerLock then
		ST.steerLock = false
		Ctl.force(nil)
	end

	if OPT.autoLogRounds and ST.activeRound then
		F.recordRoundTick(me, myStableSz, activeMode, wantBoost, dir, activeTarget, activeTargetDist, arena, threatHeads, threatSnakes, closestGap)
	end
end

ST.steerConn = nil
function F.ensureSteer()
	if ST.steerConn then
		return
	end
	ST.steerConn = RS.Heartbeat:Connect(function(dt)
		if not ST.alive then
			return
		end
		if type(dt) == "number" and dt > 0.0005 then
			local fps = math.clamp(1 / dt, 1, 1000)
			ST.lastFps = ST.lastFps * 0.85 + fps * 0.15
			local dtMs = dt * 1000
			if dtMs > ST.windowMaxDtMs then
				ST.windowMaxDtMs = dtMs
			end
		end
		if OPT.playOn or OPT.godOn or OPT.auraOn or OPT.godFarm or OPT.autoLogRounds then
			local ok, err = pcall(F.stepSteer)
			if not ok then
				F.logLuaError("stepSteer", err)
			end
		elseif ST.steerLock then
			ST.steerLock = false
			Ctl.force(nil)
		end
	end)
end
F.loadVisitedServers()
F.installTeleportFailSafe()
F.ensureSteer()
F.installPickupWatcher()
F.installUserInputWatcher()

-- Background server-pool pre-fetcher (keeps fresh public servers ready with 0ms HTTP wait for Emergency Bailout & Server Hunter!)
task.spawn(function()
	pcall(F.refreshServerPool, true)
	while ST.alive and task.wait(38) do
		pcall(F.refreshServerPool, false)
	end
end)

do
local Main = ST.Window:CreateTab({ Name = "Main", Icon = "rocket" })
local m1 = Main:CreateSection("Speed")

function F.holdBoost(on, active)
	while ST.alive and on and active() do
		pcall(Ctl.press, "boost", true)
		task.wait(0.25)
	end
	if not OPT.autoBoostOn and not OPT.speedOn and not OPT.godFarm then
		F.setBoostState(false, os.clock())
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
		OPT.autoBoostOn = on
		F.holdBoost(on, active)
	end,
})
m1:CreateToggle({
	Name = "Speed (infinite boost + always boosting)",
	Callback = function(on, active)
		OPT.speedOn = on
		genv.MERGE_INF = on or OPT.godFarm
		F.holdBoost(on, active)
		if not on and not OPT.godFarm then
			genv.MERGE_INF = false
		end
	end,
})

local m3 = Main:CreateSection("Play")
local lblTarget = m3:CreateLabel("Target: idle")
task.spawn(function()
	while ST.alive and task.wait(0.25) do
		pcall(function()
			lblTarget:SetText(ST.targetDebugText)
		end)
	end
end)

m3:CreateToggle({
	Name = "Smart auto play (ON by default for Overnight AFK)",
	Default = true,
	Callback = function(on)
		OPT.godFarm = on
		F.logUserAction("toggle_smart_auto_play", { enabled = on })
		if on then
			genv.MERGE_INF = true
		else
			if not OPT.speedOn then
				genv.MERGE_INF = false
			end
			if not OPT.autoBoostOn and not OPT.speedOn then
				F.setBoostState(false, os.clock())
			end
		end
	end,
})
m3:CreateToggle({
	Name = "Auto-enter Play portal & dismiss popups (Overnight AFK)",
	Default = true,
	Callback = function(on)
		OPT.autoEnterPortal = on
		F.logUserAction("toggle_auto_enter_portal", { enabled = on })
	end,
})
m3:CreateToggle({
	Name = "Auto-minimize script menu after portal / hop (Overnight AFK)",
	Default = true,
	Callback = function(on)
		OPT.autoMinimizeMenu = on
		F.logUserAction("toggle_auto_minimize_menu", { enabled = on })
	end,
})
m3:CreateToggle({
	Name = "Priority #1: Free White Dice (DiceNormal, fastest path)",
	Default = true,
	Callback = function(on)
		OPT.targetDice = on
		C.pickupCache.t = 0
		C.targetCache.t = 0
	end,
})
m3:CreateToggle({
	Name = "Smart Kill-Before-Dice (finish close big kill before 2x Dice)",
	Default = true,
	Callback = function(on)
		OPT.killBeforeDice = on
		C.targetCache.t = 0
		F.logUserAction("toggle_kill_before_dice", { enabled = on })
	end,
})
m3:CreateToggle({
	Name = "Auto-Pick Best Perk Cards (Turbo / Double Dash / Magnet)",
	Default = true,
	Callback = function(on)
		OPT.autoPickPerks = on
		F.logUserAction("toggle_auto_pick_perks", { enabled = on })
	end,
})
m3:CreateToggle({
	Name = "Auto-Use Active Perk (Smart Dash for kills, Dice & escapes)",
	Default = true,
	Callback = function(on)
		OPT.autoUseActivePerk = on
		F.logUserAction("toggle_auto_use_perk", { enabled = on })
	end,
})
m3:CreateToggle({
	Name = "Priority #2: Small Gifts (rarest -> least rarest)",
	Default = true,
	Callback = function(on)
		OPT.targetGifts = on
		C.pickupCache.t = 0
		C.targetCache.t = 0
	end,
})
m3:CreateToggle({
	Name = "Priority #3: PowerOrbs (OFF by default — rarely collectible)",
	Default = false,
	Callback = function(on)
		OPT.targetPowerups = on
		C.pickupCache.t = 0
		C.targetCache.t = 0
	end,
})
m3:CreateToggle({
	Name = "Smart #1 Strategy (KING: hunt #2/#3/#4 | CLIMB: evade+grow)",
	Default = true,
	Callback = function(on)
		OPT.smartLeaderboardStrategy = on
		C.targetCache.t = 0
		F.logUserAction("toggle_smart_king_strategy", { enabled = on })
	end,
})
m3:CreateToggle({
	Name = "Skip worthless cubes when huge (patrol center for Dice/Gifts)",
	Default = true,
	Callback = function(on)
		OPT.smartSkipWeakCubes = on
		C.targetCache.t = 0
		F.logUserAction("toggle_skip_weak_cubes", { enabled = on })
	end,
})
m3:CreateSlider({
	Name = "PowerOrb scan radius (Dice & Gifts scan full map)",
	Min = 150,
	Max = 1200,
	Default = 450,
	Step = 50,
	Callback = function(n)
		OPT.powerupRadius = n
	end,
})
m3:CreateToggle({
	Name = "Hunt snakes (bots & real players)",
	Default = true,
	Callback = function(on)
		OPT.huntSnakes = on
	end,
})
m3:CreateToggle({
	Name = "Snipe bigger snakes' tails (safe only)",
	Default = true,
	Callback = function(on)
		OPT.snipeBigTails = on
	end,
})
m3:CreateToggle({
	Name = "Always boost in Smart auto play (fastest growth)",
	Default = true,
	Callback = function(on)
		OPT.alwaysBoostSmart = on
	end,
})
m3:CreateToggle({
	Name = "Smart turn-braking (tight turns, stops orbiting)",
	Default = true,
	Callback = function(on)
		OPT.smartTurnBrake = on
	end,
})
m3:CreateToggle({
	Name = "Anti-corner arena ring + pincer evasion",
	Default = true,
	Callback = function(on)
		OPT.antiCornerRing = on
	end,
})
m3:CreateToggle({
	Name = "Avoid corner-trap targets near giants",
	Default = true,
	Callback = function(on)
		OPT.avoidCornerTraps = on
	end,
})
m3:CreateSlider({
	Name = "Snake hunt priority (1=cubes, 10=hunt snakes)",
	Min = 1,
	Max = 10,
	Default = 7,
	Step = 1,
	Callback = function(n)
		OPT.snakeAggression = n
	end,
})
m3:CreateSlider({
	Name = "Big cube priority (1=nearest, 10=largest)",
	Min = 1,
	Max = 10,
	Default = 8,
	Step = 1,
	Callback = function(n)
		OPT.sizePriority = n
	end,
})
m3:CreateSlider({
	Name = "Flee distance (studs from bigger snakes)",
	Min = 50,
	Max = 200,
	Default = 95,
	Step = 5,
	Callback = function(n)
		OPT.fleeRadius = n
	end,
})
m3:CreateSlider({
	Name = "Scan radius",
	Min = 100,
	Max = 800,
	Default = 420,
	Step = 25,
	Callback = function(n)
		OPT.scanRadius = n
	end,
})
m3:CreateToggle({ Name = "Auto play", Callback = function(on) OPT.playOn = on end })
m3:CreateToggle({ Name = "Auto evade", Callback = function(on) OPT.godOn = on end })
m3:CreateToggle({ Name = "Block aura (pull toward blocks in radius)", Callback = function(on) OPT.auraOn = on end })
m3:CreateSlider({ Name = "Aura radius", Min = 10, Max = 400, Default = 60, Step = 5, Callback = function(n) OPT.auraR = n end })

local m4 = Main:CreateSection("Emergency Escape & Server Hunter")
local lblServer = m4:CreateLabel(ST.serverHunterStatus)
task.spawn(function()
	while ST.alive and task.wait(0.75) do
		pcall(function()
			lblServer:SetText(ST.serverHunterStatus .. (" | pool=%d"):format(#C.serverPool))
		end)
	end
end)

m4:CreateToggle({
	Name = "NEVER DIE Bailout (Auto Server Hop -> Disconnect fallback)",
	Default = true,
	Callback = function(on)
		OPT.emergencyBailout = on
		F.logUserAction("toggle_emergency_bailout", { enabled = on })
	end,
})
m4:CreateSlider({
	Name = "Pre-Combat Tail-Bite Hop gap (real studs from tail)",
	Min = 26,
	Max = 90,
	Default = 54,
	Step = 2,
	Callback = function(n)
		OPT.bailoutTailGap = n
	end,
})
m4:CreateSlider({
	Name = "Bailout Server-Hop gap (real studs, 0 safe rays >= 0.20s)",
	Min = 34,
	Max = 100,
	Default = 64,
	Step = 2,
	Callback = function(n)
		OPT.bailoutHopGap = n
	end,
})
m4:CreateSlider({
	Name = "Last-ms Hard Disconnect gap (real studs, hard cap <= 34)",
	Min = 14,
	Max = 34,
	Default = 24,
	Step = 2,
	Callback = function(n)
		OPT.bailoutKickGap = n
	end,
})
m4:CreateToggle({
	Name = "Allow LP:Kick fail-safe (turn OFF for 100% AFK hop-only)",
	Default = true,
	Callback = function(on)
		OPT.bailoutAllowKick = on
		F.logUserAction("toggle_bailout_allow_kick", { enabled = on })
	end,
})
m4:CreateToggle({
	Name = "Skip Bailout on tiny starter snakes (< 1M / sz 9)",
	Default = true,
	Callback = function(on)
		OPT.bailoutSkipTiny = on
		F.logUserAction("toggle_bailout_skip_tiny", { enabled = on })
	end,
})
m4:CreateToggle({
	Name = "Bailout Dry-Run Test Mode (notify only — no hop/kick)",
	Default = false,
	Callback = function(on)
		OPT.bailoutDryRun = on
		F.logUserAction("toggle_bailout_dryrun", { enabled = on })
	end,
})
m4:CreateToggle({
	Name = "Auto-reload script after Server Hop (queue_on_teleport)",
	Default = true,
	Callback = function(on)
		OPT.bailoutAutoReload = on
	end,
})
m4:CreateToggle({
	Name = "Auto-hop away if a bigger giant is in this server",
	Default = false,
	Callback = function(on)
		OPT.hopAwayFromGiants = on
		F.logUserAction("toggle_hop_away_giants", { enabled = on })
	end,
})
m4:CreateToggle({
	Name = "Smart Server Hunter (hop busy servers -> kill #2/#3 -> hop)",
	Default = false,
	Callback = function(on)
		OPT.serverHunter = on
		ST.lastHunterActionT = os.clock()
		F.logUserAction("toggle_server_hunter", { enabled = on })
	end,
})
m4:CreateSlider({
	Name = "Server Hunter dry-lobby timer (sec before hopping)",
	Min = 15,
	Max = 120,
	Default = 40,
	Step = 5,
	Callback = function(n)
		OPT.hunterDrySec = n
	end,
})
m4:CreateButton({
	Name = "Smart Hop to Busy Unvisited Server Now",
	Callback = function()
		F.logUserAction("manual_smart_hop", {})
		if #C.serverPool == 0 then
			F.refreshServerPool(true)
		end
		F.executeServerHopOrDisconnect("manual_smart_hop", true, false)
	end,
})
m4:CreateButton({
	Name = "Emergency Disconnect Now (Keep Size)",
	Callback = function()
		F.hardDisconnectNow("manual_emergency_disconnect")
	end,
})

end

do
local Up = ST.Window:CreateTab({ Name = "Upgrades", Icon = "gem" })
local u1 = Up:CreateSection("Points & Gem Upgrades")
local names = { "Speed", "Boost Tank", "Boost Recharge", "Magnet", "Agility", "Cooldown" }
local pick = { true, true, true, true, true, true }

function F.points()
	local ok, n = pcall(function()
		return tonumber(MS.HudScreen.Top.Stats.Badge.Count.Text)
	end)
	return ok and n or 0
end

local lblPts = u1:CreateLabel("Points: ? | Perks: 0")
task.spawn(function()
	while ST.alive and task.wait(1) do
		pcall(function()
			lblPts:SetText(("Points: %d | Perks: %d (%s) | GemUpg: %d"):format(
				F.points(), ST.perksPickedCount, ST.activePerkName, ST.gemUpgradesBought
			))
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

function F.spend()
	for i = 1, 6 do
		if pick[i] and F.points() > 0 then
			pcall(Ctl.press, "stat" .. i, true)
			pcall(Ctl.press, "stat" .. i, false)
			task.wait(0.20)
		end
	end
end

u1:CreateToggle({
	Name = "Auto spend stat points (ON by default)",
	Default = true,
	Callback = function(on)
		OPT.autoSpendPoints = on
	end,
})
u1:CreateToggle({
	Name = "Auto upgrade abilities with Gems/Diamonds (Robux-safe)",
	Default = true,
	Callback = function(on)
		OPT.autoGemUpgrades = on
	end,
})
u1:CreateButton({ Name = "Spend points now", Callback = F.spend })
u1:CreateButton({
	Name = "Upgrade abilities with Gems now",
	Callback = function()
		local n = F.upgradeAbilitiesWithGems()
		F.N("Gem Upgrades", n > 0 and ("Upgraded " .. n .. " abilities") or "No affordable Gem upgrades found")
	end,
})
u1:CreateButton({
	Name = "Pick Best Perk Card Now",
	Callback = function()
		ST.lastPerkCheckT = 0
		if not F.checkAndPickBestPerk() then
			F.N("Perks", "No pending perk cards found right now")
		end
	end,
})

-- Always-on background loops (controlled cleanly by OPT.* flags, independent of UI Default callback quirk!)
task.spawn(function()
	while ST.alive do
		if OPT.autoSpendPoints and F.points() > 0 then
			pcall(F.spend)
			task.wait(0.45)
		else
			task.wait(1.5)
		end
	end
end)

task.spawn(function()
	task.wait(4)
	while ST.alive do
		if OPT.autoGemUpgrades then
			pcall(F.upgradeAbilitiesWithGems)
		end
		task.wait(12)
	end
end)

task.spawn(function()
	task.wait(2.5)
	while ST.alive do
		if OPT.autoPickPerks then
			pcall(F.checkAndPickBestPerk)
		end
		task.wait(1.5)
	end
end)

end

do
local Rew = ST.Window:CreateTab({ Name = "Rewards", Icon = "gift" })
local r1 = Rew:CreateSection("Playtime Gifts & Free Wheel")

local lblRew = r1:CreateLabel("Wheel: ? | Quests claimed: 0")
task.spawn(function()
	while ST.alive and task.wait(2) do
		pcall(function()
			local _, qBadge = F.findQuestsHudButton()
			lblRew:SetText(("Wheel: %d (spun %d) | Quests ready: %d (claimed %d)"):format(
				F.getFreeWheelSpins(), ST.wheelSpinsUsed, qBadge, ST.questsClaimedCount
			))
		end)
	end
end)

r1:CreateToggle({
	Name = "Auto claim Quests (Daily / Weekly / Achievements — ON by default)",
	Default = true,
	Callback = function(on)
		OPT.autoClaimQuests = on
		F.logUserAction("toggle_auto_claim_quests", { enabled = on })
	end,
})
r1:CreateToggle({
	Name = "Auto claim playtime gifts + 1h Big Prize (ON by default)",
	Default = true,
	Callback = function(on)
		OPT.autoPlaytimeGifts = on
	end,
})
r1:CreateToggle({
	Name = "Auto spin FREE Wheel spins (ON by default, Robux-safe)",
	Default = true,
	Callback = function(on)
		OPT.autoSpinWheel = on
	end,
})
r1:CreateButton({
	Name = "Claim quests now (Daily / Weekly / Achievements)",
	Callback = function()
		local n = F.claimQuests(true)
		F.N("Quests", n > 0 and ("Claimed " .. n .. " quest rewards!") or "No claimable quests found right now")
	end,
})
r1:CreateButton({
	Name = "Claim playtime gifts now",
	Callback = function()
		local n = F.claimGifts()
		F.N("Playtime Gifts", n > 0 and ("Claimed " .. n .. " gifts") or "No unclaimed playtime gifts ready")
	end,
})
r1:CreateButton({
	Name = "Spin FREE wheel now",
	Callback = function()
		if F.spinFreeWheelOnce() then
			F.N("Wheel", "Spun free wheel!")
		else
			F.N("Wheel", "No free spins available right now")
		end
	end,
})

-- Always-on background loops for Quests, Playtime Gifts & Free Wheel
task.spawn(function()
	task.wait(4)
	while ST.alive do
		if OPT.autoClaimQuests then
			pcall(F.claimQuests, false)
		end
		task.wait(18)
	end
end)

task.spawn(function()
	task.wait(3)
	while ST.alive do
		if OPT.autoPlaytimeGifts then
			pcall(F.claimGifts)
		end
		task.wait(15)
	end
end)

task.spawn(function()
	task.wait(5)
	while ST.alive do
		if OPT.autoSpinWheel and F.getFreeWheelSpins() > 0 then
			pcall(F.spinFreeWheelOnce)
			task.wait(5.5)
		else
			task.wait(8)
		end
	end
end)

end

do
local Lvl = ST.Window:CreateTab({ Name = "Level", Icon = "crosshair" })
local l1 = Lvl:CreateSection("Level")
local lvAmt = 50
l1:CreateSlider({ Name = "Set level amount", Min = 1, Max = 999, Default = 50, Step = 1, Callback = function(n) lvAmt = n end })

function F.setLevel()
	local t = MS.HudScreen.Top
	t.Level.Text = "Level " .. lvAmt
end

l1:CreateButton({
	Name = "Set level (visual)",
	Callback = function()
		pcall(F.setLevel)
		F.N("Level", "Visual level set to " .. lvAmt)
	end,
})
F.loop(l1, "Keep visual level", 0.5, F.setLevel)

end

do
local Vis = ST.Window:CreateTab({ Name = "Visuals", Icon = "eye" })
local v1 = Vis:CreateSection("ESP")
C.hl = {}

v1:CreateToggle({
	Name = "Cube threat ESP (red = bigger/equal, green = prey)",
	Callback = function(on, active)
		if not on then
			for _, h in pairs(C.hl) do
				h:Destroy()
			end
			C.hl = {}
			return
		end
		while ST.alive and active() do
			local me = F.myCube()
			local v = F.view()
			if me and v then
				local now = os.clock()
				local myStSz = F.getStableSizeX(me, now)
				local seen = {}
				for _, c in ipairs(v:GetChildren()) do
					if c.Name == "Snake" and c ~= me.Parent then
						for _, p in ipairs(c:GetChildren()) do
							if p:IsA("MeshPart") and p.Position.Y > -500 then
								seen[p] = true
								local h = C.hl[p]
								if not h then
									h = Instance.new("Highlight")
									h.FillTransparency = 0.5
									h.Parent = p
									C.hl[p] = h
								end
								h.FillColor = F.getStableSizeX(p, now) >= myStSz * 0.995
									and Color3.fromRGB(255, 60, 60)
									or Color3.fromRGB(60, 255, 120)
							end
						end
					end
				end
				for p, h in pairs(C.hl) do
					if not seen[p] then
						h:Destroy()
						C.hl[p] = nil
					end
				end
			end
			task.wait(0.4)
		end
	end,
})

C.pickupHl = {}
v1:CreateToggle({
	Name = "Dice/Gift/Orb ESP (gold=Dice, pink/red=Gift, cyan=Orb)",
	Callback = function(on, active)
		if not on then
			for _, h in pairs(C.pickupHl) do
				pcall(function() h:Destroy() end)
			end
			C.pickupHl = {}
			return
		end
		while ST.alive and active() do
			local me = F.myCube()
			if me then
				local dList, gList, pList = F.scanWorldPickups(me)
				local seen = {}
				local function tagList(list, fillCol, transp)
					for _, pk in ipairs(list) do
						local targetObj = pk.root or pk.part
						if targetObj and targetObj.Parent then
							seen[targetObj] = true
							local h = C.pickupHl[targetObj]
							if not h then
								h = Instance.new("Highlight")
								h.FillTransparency = transp
								h.OutlineColor = Color3.fromRGB(255, 255, 255)
								h.Parent = targetObj
								C.pickupHl[targetObj] = h
							end
							h.FillColor = fillCol
						end
					end
				end
				tagList(dList, Color3.fromRGB(255, 215, 40), 0.22)
				tagList(gList, Color3.fromRGB(255, 70, 170), 0.25)
				tagList(pList, Color3.fromRGB(40, 220, 255), 0.38)
				for obj, h in pairs(C.pickupHl) do
					if not seen[obj] then
						pcall(function() h:Destroy() end)
						C.pickupHl[obj] = nil
					end
				end
			end
			task.wait(0.35)
		end
		for _, h in pairs(C.pickupHl) do
			pcall(function() h:Destroy() end)
		end
		C.pickupHl = {}
	end,
})

ST.oldL = nil
v1:CreateToggle({
	Name = "Fullbright",
	Callback = function(on, active)
		if not on then
			if ST.oldL then
				Lighting.Brightness, Lighting.ClockTime, Lighting.FogEnd, Lighting.GlobalShadows, Lighting.Ambient =
					ST.oldL.b, ST.oldL.c, ST.oldL.f, ST.oldL.g, ST.oldL.a
				ST.oldL = nil
			end
			return
		end
		ST.oldL = {
			b = Lighting.Brightness,
			c = Lighting.ClockTime,
			f = Lighting.FogEnd,
			g = Lighting.GlobalShadows,
			a = Lighting.Ambient,
		}
		while ST.alive and active() do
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
		while ST.alive and on and active() do
			Cam.FieldOfView = fovVal
			task.wait(0.1)
		end
	end,
})
v1:CreateSlider({ Name = "FOV", Min = 30, Max = 120, Default = 70, Step = 1, Callback = function(n) fovVal = n end })

end

do
local Set = ST.Window:CreateTab({ Name = "Settings", Icon = "settings" })

local logSec = Set:CreateSection("Round Telemetry (JSON)")
local lblLog = logSec:CreateLabel(ST.logStatusText)
task.spawn(function()
	while ST.alive and task.wait(0.75) do
		pcall(function()
			lblLog:SetText(ST.logStatusText)
		end)
	end
end)

logSec:CreateToggle({
	Name = "Auto-log every round to JSON (" .. CONFIG.LOG_FILE .. ")",
	Default = true,
	Callback = function(on)
		OPT.autoLogRounds = on
	end,
})
logSec:CreateToggle({
	Name = "Real-time live stream (" .. CONFIG.LIVE_LOG_FILE .. ") [USER]/[BOT]",
	Default = true,
	Callback = function(on)
		OPT.liveTelemetry = on
	end,
})
logSec:CreateToggle({
	Name = "Auto-compress logs to " .. CONFIG.ZIP_FILE .. " (ON by default)",
	Default = true,
	Callback = function(on)
		OPT.autoZipLogs = on
	end,
})
logSec:CreateButton({
	Name = "Compress logs now (" .. CONFIG.ZIP_FILE .. ")",
	Callback = function()
		F.flushLiveTelemetry(true)
		ST.zipBinaryBlocked = false -- Re-test binary .zip on manual click
		local ok, zBytes, rBytes, errInfo = F.compressTelemetryLogsNow(true)
		if ok then
			local kb = math.max(1, math.floor(zBytes / 1024 + 0.5))
			if ST.lastZipMode == "zip" then
				local pct = rBytes > 0 and math.floor((1 - zBytes / rBytes) * 100 + 0.5) or 0
				F.N("Telemetry ZIP", ("Saved %s (%dKB, -%d%%)"):format(CONFIG.ZIP_FILE, kb, pct))
			else
				F.N("Telemetry Bundle", ("Executor blocked .zip (%s) -> saved %s (%dKB)"):format(tostring(errInfo), CONFIG.BUNDLE_FILE, kb))
			end
		else
			F.N("Telemetry ZIP Failed", tostring(errInfo or "unknown error"))
		end
	end,
})
logSec:CreateButton({
	Name = "Copy live_round.json (current round stream)",
	Callback = function()
		F.flushLiveTelemetry(true)
		local raw = nil
		if ST.fsSupported and type(isfile) == "function" and isfile(CONFIG.LIVE_LOG_FILE) then
			local okR, txt = pcall(readfile, CONFIG.LIVE_LOG_FILE)
			if okR and type(txt) == "string" and #txt > 0 then
				raw = txt
			end
		end
		if not raw and #C.liveAllLines > 0 then
			raw = table.concat(C.liveAllLines, "\n") .. "\n"
		end
		local copyFn = setclipboard or toclipboard
		if raw and copyFn then
			pcall(copyFn, raw)
			F.N("Live Telemetry", ("Copied %d live lines (%d chars)"):format(ST.liveLinesWritten, #raw))
		else
			F.N("Live Telemetry", ("Lines logged: %d — file: %s"):format(ST.liveLinesWritten, CONFIG.LIVE_LOG_FILE))
		end
	end,
})

logSec:CreateButton({
	Name = "Save live round snapshot now",
	Callback = function()
		if not ST.activeRound then
			F.N("Telemetry", "No active round running")
			return
		end
		local saved = F.finalizeAndSaveRound("manual_snapshot", true)
		local me = F.myCube()
		if me then
			F.beginNewRound(me)
		end
		if saved then
			F.N("Telemetry", "Saved snapshot #" .. saved.roundId)
		end
	end,
})

logSec:CreateButton({
	Name = "Copy latest round JSON",
	Callback = function()
		local store = F.loadStoredLogStore()
		if #store.rounds == 0 then
			F.N("Telemetry", "No rounds logged yet")
			return
		end
		local latest = store.rounds[#store.rounds]
		local okEnc, jsonStr = pcall(function()
			return HttpService:JSONEncode(latest)
		end)
		local copyFn = setclipboard or toclipboard
		if okEnc and copyFn then
			pcall(copyFn, jsonStr)
			F.N("Telemetry", ("Copied round #%d (%d chars)"):format(latest.roundId or #store.rounds, #jsonStr))
		else
			F.N("Telemetry", "Clipboard unavailable — grab " .. CONFIG.LOG_FILE)
		end
	end,
})

logSec:CreateButton({
	Name = "Copy ALL rounds JSON",
	Callback = function()
		local store = F.loadStoredLogStore()
		if #store.rounds == 0 then
			F.N("Telemetry", "No rounds logged yet")
			return
		end
		local okEnc, jsonStr = pcall(function()
			return HttpService:JSONEncode(store)
		end)
		local copyFn = setclipboard or toclipboard
		if okEnc and copyFn then
			pcall(copyFn, jsonStr)
			F.N("Telemetry", ("Copied %d rounds (%d chars)"):format(#store.rounds, #jsonStr))
		else
			F.N("Telemetry", "Clipboard unavailable — grab " .. CONFIG.LOG_FILE)
		end
	end,
})

logSec:CreateButton({
	Name = "Copy UI Screens Dump (Wheel / Perks / Gem Upgrades)",
	Callback = function()
		local dump = F.buildUiScreensDump()
		local okEnc, jsonStr = pcall(function() return HttpService:JSONEncode(dump) end)
		local copyFn = setclipboard or toclipboard
		if okEnc and copyFn then
			pcall(copyFn, jsonStr)
			F.N("UI Dump", ("Copied %d screens (%d chars)"):format(#dump.screens, #jsonStr))
		else
			F.N("UI Dump", ("Found %d screens"):format(#dump.screens))
		end
	end,
})

logSec:CreateButton({
	Name = "Copy Detected Pickups & Workspace Tree",
	Callback = function()
		local dump = F.buildWorkspacePickupDebugDump(F.myCube())
		local okEnc, jsonStr = pcall(function()
			return HttpService:JSONEncode(dump)
		end)
		local copyFn = setclipboard or toclipboard
		if okEnc and copyFn then
			pcall(copyFn, jsonStr)
			F.N(
				"Pickup Scan",
				("Copied: %d dice, %d gifts, %d orbs (%d chars)"):format(
					#dump.detectedDiceNow,
					#dump.detectedGiftsNow,
					#dump.detectedPowerupsNow,
					#jsonStr
				)
			)
		else
			F.N("Pickup Scan", ("Found %d dice, %d gifts, %d orbs"):format(#dump.detectedDiceNow, #dump.detectedGiftsNow, #dump.detectedPowerupsNow))
		end
	end,
})

logSec:CreateButton({
	Name = "Clear rounds.json log",
	Callback = function()
		local emptyStore = {
			schemaVersion = "2.0",
			scriptVersion = CONFIG.SCRIPT_VERSION,
			rounds = {},
		}
		F.persistLogStore(emptyStore)
		F.N("Telemetry", "Cleared " .. CONFIG.LOG_FILE)
	end,
})

local s = Set:CreateSection("Misc")
ST.idle = LP.Idled:Connect(function()
	if OPT.antiAfk then
		pcall(function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton2(Vector2.new())
		end)
	end
end)

s:CreateToggle({
	Name = "Anti AFK (ON by default for Overnight AFK)",
	Default = true,
	Callback = function(on)
		OPT.antiAfk = on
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
	Name = "Server Hop (auto-reloads & enters portal)",
	Callback = function()
		F.logUserAction("manual_settings_server_hop", {})
		if #C.serverPool == 0 then
			F.refreshServerPool(true)
		end
		F.executeServerHopOrDisconnect("manual_settings_hop", true, false)
	end,
})

s:CreateButton({
	Name = "Rejoin (auto-reloads & enters portal)",
	Callback = function()
		F.saveHandoffState("manual_rejoin")
		F.queueSelfOnTeleport()
		TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LP)
	end,
})

s:CreateButton({
	Name = "Copy Job Id",
	Callback = function()
		if setclipboard then
			setclipboard(game.JobId)
		end
		F.N("Server", game.JobId)
	end,
})

end

-- Cleanly tear down connections & flush any active round when reloading from GitHub
genv.MERGE_CLEANUP = function()
	if OPT.autoLogRounds and ST.activeRound then
		pcall(F.finalizeAndSaveRound, "script_reloaded", true)
	end
	ST.alive = false
	OPT.playOn, OPT.godOn, OPT.auraOn, OPT.godFarm = false, false, false, false
	OPT.autoBoostOn, OPT.speedOn = false, false
	ST.currentTarget, ST.currentTargetRoot, ST.currentTargetIsSnake, ST.currentTargetKind, ST.currentTargetRivalRank = nil, nil, false, "none", 0
	ST.currentHeading, ST.prevHeadPos, ST.bypassSide, ST.bypassTargetPart = nil, nil, 0, nil
	ST.isFleeingState, ST.lastFleeDir, ST.orbitSign, ST.jukeSide, ST.jukeUntil, ST.fleeLockUntil = false, nil, 0, 0, 0, 0
	ST.lockPart, ST.antiCircleDir, ST.antiCircleUntil, ST.lastKnownMyExact = nil, nil, 0, nil
	C.trailBuf = {}
	C.arenaCache.data = nil
	genv.MERGE_INF = false
	if ST.steerConn then
		ST.steerConn:Disconnect()
		ST.steerConn = nil
	end
	F.flushLiveTelemetry(true)
	pcall(F.scheduleTelemetryZip, true, true)
	if ST.pickupAddedConn then
		ST.pickupAddedConn:Disconnect()
		ST.pickupAddedConn = nil
	end
	if ST.inputBeganConn then
		ST.inputBeganConn:Disconnect()
		ST.inputBeganConn = nil
	end
	if ST.inputChangedConn then
		ST.inputChangedConn:Disconnect()
		ST.inputChangedConn = nil
	end
	if ST.teleportFailConn then
		ST.teleportFailConn:Disconnect()
		ST.teleportFailConn = nil
	end
	if ST.idle then
		ST.idle:Disconnect()
		ST.idle = nil
	end
	pcall(Ctl.force, nil)
	pcall(Ctl.press, "boost", false)
	for _, h in pairs(C.hl) do
		pcall(function()
			h:Destroy()
		end)
	end
	C.hl = {}
	for _, h in pairs(C.pickupHl) do
		pcall(function()
			h:Destroy()
		end)
	end
	C.pickupHl = {}
	if ST.oldL then
		Lighting.Brightness, Lighting.ClockTime, Lighting.FogEnd, Lighting.GlobalShadows, Lighting.Ambient =
			ST.oldL.b, ST.oldL.c, ST.oldL.f, ST.oldL.g, ST.oldL.a
		ST.oldL = nil
	end
	if ST.Window and type(ST.Window.Destroy) == "function" then
		pcall(function()
			ST.Window:Destroy()
		end)
	end
end

-- If we arrived via Emergency Bailout or Server Hunter hop, restore Smart Auto Play & Hunter state automatically!
do
	local handoff = F.consumeHandoffState()
	if handoff then
		if handoff.emergencyBailout ~= nil then OPT.emergencyBailout = handoff.emergencyBailout end
		if handoff.bailoutAllowKick ~= nil then OPT.bailoutAllowKick = handoff.bailoutAllowKick end
		if handoff.hopAwayFromGiants ~= nil then OPT.hopAwayFromGiants = handoff.hopAwayFromGiants end
		if handoff.serverHunter ~= nil then OPT.serverHunter = handoff.serverHunter end
		if handoff.autoEnterPortal ~= nil then OPT.autoEnterPortal = handoff.autoEnterPortal end
		if handoff.autoMinimizeMenu ~= nil then OPT.autoMinimizeMenu = handoff.autoMinimizeMenu end
		if handoff.autoClaimQuests ~= nil then OPT.autoClaimQuests = handoff.autoClaimQuests end
		if handoff.antiAfk ~= nil then OPT.antiAfk = handoff.antiAfk end
		if handoff.godFarm ~= nil then
			OPT.godFarm = handoff.godFarm
			genv.MERGE_INF = OPT.godFarm
		end
		if OPT.autoMinimizeMenu then
			task.delay(0.6, F.minimizeScriptMenu)
		end
		SN:Notify({
			Title = "Merge.io v" .. CONFIG.SCRIPT_VERSION,
			Content = ("Resumed (%s) | AutoPlay=%s | AutoPortal=%s"):format(
				tostring(handoff.reason), tostring(OPT.godFarm), tostring(OPT.autoEnterPortal)
			),
			Duration = 4,
		})
	else
		SN:Notify({ Title = "Merge.io", Content = "Custom build v" .. CONFIG.SCRIPT_VERSION .. " loaded", Duration = 3 })
		task.delay(3, function() if ST.alive and OPT.autoZipLogs then pcall(F.compressTelemetryLogsNow, false) end end)
	end
end
