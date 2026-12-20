-- Polyline Morph v1.2  (Comp script)  by vizion1y - coded with Claude
-- Select any number of Polygon masks or sPolygons (all the same type).
-- Creates "<FirstShape>_Morph" that morphs through all of them in node order
-- (left to right in the Node Editor, top to bottom if they are stacked),
-- even when the shapes have different point counts.

-- ===================== CONFIGURATION =====================
local SECONDS_PER_SHAPE = 1       -- time between two shapes (uses the comp frame rate)
local EASE            = true      -- true = ease in/out on every shape, false = linear
local MODE            = "exact"   -- "exact":    every shape stays exactly as drawn, points get added to the smaller ones
                                  -- "resample": evenly spaced points on all shapes (better for very different shapes)
local RESAMPLE_POINTS = 0         -- "resample" only: number of points, 0 = auto
local AUTO_ALIGN      = true      -- match direction and start point so the morph doesn't twist
-- =========================================================

local VERSION = "Polyline Morph v1.2"
local comp = comp or fu:GetCurrentComp()
local SUPPORTED = { PolylineMask = true, sPolygon = true }

local function msg(s) print("[" .. VERSION .. "] " .. s) end

-- ---------- reading ----------

local function toPoints(poly)
	local raw = poly.Points or {}
	local list = {}
	if #raw > 0 then
		for i = 1, #raw do list[i] = raw[i] end
	else
		local keys = {}
		for k in pairs(raw) do if type(k) == "number" then keys[#keys + 1] = k end end
		table.sort(keys)
		for i, k in ipairs(keys) do list[i] = raw[k] end
	end
	local pts = {}
	for i, p in ipairs(list) do
		pts[i] = { x = p.X or 0, y = p.Y or 0, lx = p.LX or 0, ly = p.LY or 0, rx = p.RX or 0, ry = p.RY or 0 }
	end
	return pts, (poly.Closed == true)
end

local function readPolyline(tool, t)
	local ok, r = pcall(function() return tool:GetBezierPolyline(t) end)
	if ok and type(r) == "table" and r.Value and r.Value.Points then
		return toPoints(r.Value)
	end
	local st = tool:SaveSettings()
	local te = st and st.Tools and st.Tools[tool.Name]
	local inp = te and te.Inputs and te.Inputs.Polyline
	if not inp then return nil end
	if inp.Value and inp.Value.Points then return toPoints(inp.Value) end
	if inp.SourceOp and st.Tools[inp.SourceOp] then
		local kfs = st.Tools[inp.SourceOp].KeyFrames or {}
		local before, after
		for k, kf in pairs(kfs) do
			if type(k) == "number" and type(kf) == "table" and kf.Value then
				if k <= t then
					if not before or k > before then before = k end
				elseif not after or k < after then
					after = k
				end
			end
		end
		local key = before or after
		if key then return toPoints(kfs[key].Value) end
	end
	return nil
end

-- ---------- geometry ----------

local function segCount(pts, closed) return closed and #pts or (#pts - 1) end

local function ctrl(pts, i)
	local n = #pts
	local p, q = pts[i], pts[i % n + 1]
	return p.x, p.y, p.x + p.rx, p.y + p.ry, q.x + q.lx, q.y + q.ly, q.x, q.y
end

local function bez(x0, y0, x1, y1, x2, y2, x3, y3, t)
	local u = 1 - t
	local a, b, c, d = u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t
	return a * x0 + b * x1 + c * x2 + d * x3, a * y0 + b * y1 + c * y2 + d * y3
end

local function segLen(pts, i)
	local x0, y0, x1, y1, x2, y2, x3, y3 = ctrl(pts, i)
	local len, px, py = 0, x0, y0
	for s = 1, 16 do
		local x, y = bez(x0, y0, x1, y1, x2, y2, x3, y3, s / 16)
		len = len + math.sqrt((x - px) ^ 2 + (y - py) ^ 2)
		px, py = x, y
	end
	return len
end

local function signedArea(pts)
	local a = 0
	for i = 1, #pts do
		local x0, y0, x1, y1, x2, y2, x3, y3 = ctrl(pts, i)
		local px, py = x0, y0
		for s = 1, 8 do
			local x, y = bez(x0, y0, x1, y1, x2, y2, x3, y3, s / 8)
			a = a + (px * y - x * py)
			px, py = x, y
		end
	end
	return a / 2
end

local function reversed(pts)
	local r = {}
	for i = #pts, 1, -1 do
		local p = pts[i]
		r[#r + 1] = { x = p.x, y = p.y, lx = p.rx, ly = p.ry, rx = p.lx, ry = p.ly }
	end
	return r
end

-- split segment i at t = 0.5 (shape stays identical)
local function splitSeg(pts, i)
	local n = #pts
	local j = i % n + 1
	local x0, y0, x1, y1, x2, y2, x3, y3 = ctrl(pts, i)
	local ax, ay = (x0 + x1) / 2, (y0 + y1) / 2
	local bx, by = (x1 + x2) / 2, (y1 + y2) / 2
	local cx, cy = (x2 + x3) / 2, (y2 + y3) / 2
	local dx, dy = (ax + bx) / 2, (ay + by) / 2
	local ex, ey = (bx + cx) / 2, (by + cy) / 2
	local mx, my = (dx + ex) / 2, (dy + ey) / 2
	pts[i].rx, pts[i].ry = ax - x0, ay - y0
	pts[j].lx, pts[j].ly = cx - x3, cy - y3
	table.insert(pts, i + 1, { x = mx, y = my, lx = dx - mx, ly = dy - my, rx = ex - mx, ry = ey - my })
end

local function addPoints(pts, closed, target)
	while #pts < target do
		local best, bestLen = 1, -1
		for i = 1, segCount(pts, closed) do
			local l = segLen(pts, i)
			if l > bestLen then best, bestLen = i, l end
		end
		splitSeg(pts, best)
	end
end

local function resample(pts, closed, count)
	local dense = {}
	for i = 1, segCount(pts, closed) do
		local x0, y0, x1, y1, x2, y2, x3, y3 = ctrl(pts, i)
		for s = 0, 63 do
			local x, y = bez(x0, y0, x1, y1, x2, y2, x3, y3, s / 64)
			dense[#dense + 1] = { x, y }
		end
	end
	local last = closed and pts[1] or pts[#pts]
	dense[#dense + 1] = { last.x, last.y }
	local cum = { 0 }
	for i = 2, #dense do
		cum[i] = cum[i - 1] + math.sqrt((dense[i][1] - dense[i - 1][1]) ^ 2 + (dense[i][2] - dense[i - 1][2]) ^ 2)
	end
	local total = cum[#cum]
	local out, k = {}, 2
	local steps = closed and count or (count - 1)
	for i = 0, count - 1 do
		local d = total * i / steps
		while k < #cum and cum[k] < d do k = k + 1 end
		local seg = cum[k] - cum[k - 1]
		local f = seg > 0 and (d - cum[k - 1]) / seg or 0
		out[#out + 1] = {
			x = dense[k - 1][1] + (dense[k][1] - dense[k - 1][1]) * f,
			y = dense[k - 1][2] + (dense[k][2] - dense[k - 1][2]) * f,
			lx = 0, ly = 0, rx = 0, ry = 0 }
	end
	-- smooth handles (Catmull-Rom style)
	local n = #out
	for i = 1, n do
		local prev, nxt = out[i - 1], out[i + 1]
		if closed then prev, nxt = out[(i - 2) % n + 1], out[i % n + 1] end
		if prev and nxt then
			local tx, ty = (nxt.x - prev.x) / 6, (nxt.y - prev.y) / 6
			out[i].lx, out[i].ly, out[i].rx, out[i].ry = -tx, -ty, tx, ty
		end
	end
	return out
end

local function centroid(pts)
	local cx, cy = 0, 0
	for _, p in ipairs(pts) do cx, cy = cx + p.x, cy + p.y end
	return cx / #pts, cy / #pts
end

local function bestShift(a, b)
	local n = #a
	local ax, ay = centroid(a)
	local bx, by = centroid(b)
	local best, bestErr = 0, math.huge
	for s = 0, n - 1 do
		local err = 0
		for i = 1, n do
			local q = b[(i - 1 + s) % n + 1]
			err = err + ((a[i].x - ax) - (q.x - bx)) ^ 2 + ((a[i].y - ay) - (q.y - by)) ^ 2
			if err >= bestErr then break end
		end
		if err < bestErr then best, bestErr = s, err end
	end
	local r = {}
	for i = 1, n do r[i] = b[(i - 1 + best) % n + 1] end
	return r
end

-- Polygon masks use 0-1 on both axes of the frame, so X is stretched by the aspect ratio.
-- Geometry is done in square units and converted back when writing.
local function scaleX(pts, f)
	for _, p in ipairs(pts) do p.x, p.lx, p.rx = p.x * f, p.lx * f, p.rx * f end
end

local function frameAspect(id)
	if id ~= "PolylineMask" then return 1 end
	local w = tonumber(comp:GetPrefs("Comp.FrameFormat.Width")) or 1920
	local h = tonumber(comp:GetPrefs("Comp.FrameFormat.Height")) or 1080
	return (h > 0) and (w / h) or 1
end

local function dist2(p, q) return (p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 end

-- ---------- writing ----------

local function f6(v) return string.format("%.6f", v) end

local function polyText(pts, closed)
	local parts = {}
	for i, p in ipairs(pts) do
		parts[i] = "{ X = " .. f6(p.x) .. ", Y = " .. f6(p.y) ..
			", LX = " .. f6(p.lx) .. ", LY = " .. f6(p.ly) ..
			", RX = " .. f6(p.rx) .. ", RY = " .. f6(p.ry) .. " }"
	end
	return "Polyline { Closed = " .. tostring(closed) .. ", Points = { " .. table.concat(parts, ", ") .. " } }"
end

local function uniqueName(base)
	local name, i = base, 1
	while comp:FindTool(name) or comp:FindTool(name .. "Polyline") do
		name = base .. i
		i = i + 1
	end
	return name
end

local function copyInputs(src, dst, t)
	for _, inp in pairs(src:GetInputList()) do
		local a = inp:GetAttrs()
		local id, dt = a.INPS_ID, a.INPS_DataType
		if id and (dt == "Number" or dt == "Point" or dt == "FuID")
			and not id:find("Polyline") and not id:find("Nest") and not id:find("ShapeRasterizer")
			and not inp:GetConnectedOutput() then
			local v = src:GetInput(id, t)
			if v ~= nil then pcall(function() dst:SetInput(id, v) end) end
		end
	end
end

-- ---------- main ----------

local function run()
	if not comp then msg("No comp open.") return end
	local sel = {}
	for _, t in pairs(comp:GetToolList(true)) do sel[#sel + 1] = t end
	if #sel < 2 then msg("Select at least two shapes (Polygon masks or sPolygons).") return end

	local id = sel[1]:GetAttrs().TOOLS_RegID
	for _, t in ipairs(sel) do
		local tid = t:GetAttrs().TOOLS_RegID
		if not SUPPORTED[tid] then msg(t.Name .. " is not a Polygon mask or sPolygon (" .. tostring(tid) .. ").") return end
		if tid ~= id then msg("All shapes must be the same type (only Polygons or only sPolygons).") return end
	end

	-- order by node position: left to right, then top to bottom
	local flow = comp.CurrentFrame and comp.CurrentFrame.FlowView
	local pos = {}
	for i, t in ipairs(sel) do
		local x, y = 0, i
		if flow then
			local px, py = flow:GetPos(t)
			if px then x, y = px, py end
		end
		pos[t.Name] = { x, y }
	end
	table.sort(sel, function(p, q)
		local a, b = pos[p.Name], pos[q.Name]
		if math.abs(a[1] - b[1]) > 0.5 then return a[1] < b[1] end
		return a[2] < b[2]
	end)

	local t0 = comp.CurrentTime
	local shapes, closed = {}, nil
	for i, t in ipairs(sel) do
		local pts, c = readPolyline(t, t0)
		if not pts or #pts < 2 then msg("Couldn't read the shape of " .. t.Name .. ".") return end
		if closed == nil then closed = c
		elseif c ~= closed then msg("Mixed open and closed shapes (" .. t.Name .. ").") return end
		shapes[i] = pts
	end

	local aspect = frameAspect(id)
	for _, s in ipairs(shapes) do scaleX(s, aspect) end

	if AUTO_ALIGN then
		for i = 2, #shapes do
			local a, b = shapes[i - 1], shapes[i]
			if closed then
				if (signedArea(shapes[1]) > 0) ~= (signedArea(b) > 0) then shapes[i] = reversed(b) end
			elseif dist2(a[1], b[#b]) + dist2(a[#a], b[1]) < dist2(a[1], b[1]) + dist2(a[#a], b[#b]) then
				shapes[i] = reversed(b)
			end
		end
	end

	if MODE == "resample" then
		local n = RESAMPLE_POINTS
		if not n or n < 3 then
			n = 0
			for _, s in ipairs(shapes) do n = math.max(n, #s) end
			n = math.max(32, 2 * n)
		end
		for i, s in ipairs(shapes) do shapes[i] = resample(s, closed, n) end
	else
		local n = 0
		for _, s in ipairs(shapes) do n = math.max(n, #s) end
		for _, s in ipairs(shapes) do addPoints(s, closed, n) end
	end

	if AUTO_ALIGN and closed then
		for i = 2, #shapes do shapes[i] = bestShift(shapes[i - 1], shapes[i]) end
	end

	for _, s in ipairs(shapes) do scaleX(s, 1 / aspect) end

	local fps = tonumber(comp:GetPrefs("Comp.FrameFormat.Rate")) or 24
	local step = math.max(1, math.floor(fps * SECONDS_PER_SHAPE + 0.5))
	local count = #shapes
	local keys = {}
	for i, s in ipairs(shapes) do
		local t = t0 + (i - 1) * step
		local v = f6((i - 1) / (count - 1))
		local k = "[" .. t .. "] = { " .. v .. ", "
		if EASE then
			if i > 1 then k = k .. "LH = { " .. f6(t - step / 3) .. ", " .. v .. " }, " end
			if i < count then k = k .. "RH = { " .. f6(t + step / 3) .. ", " .. v .. " }, " end
			k = k .. "Flags = { LockedY = true }, "
		else
			k = k .. "Flags = { Linear = true, LockedY = true }, "
		end
		keys[i] = k .. "Value = " .. polyText(s, closed) .. " }"
	end

	local first = sel[1]
	local name = uniqueName(first.Name .. "_Morph")
	local spl = name .. "Polyline"
	local text = "{ Tools = ordered() { " ..
		name .. " = " .. id .. " { Inputs = { Polyline = Input { SourceOp = \"" .. spl .. "\", Source = \"Value\" } } }, " ..
		spl .. " = BezierSpline { SplineColor = { Red = 173, Green = 255, Blue = 47 }, KeyFrames = { " ..
		table.concat(keys, ", ") .. " } } } }"

	local tbl = bmd.readstring(text)
	if not tbl then msg("Internal error: couldn't build the settings.") return end

	comp:StartUndo("Polyline Morph")
	comp:Lock()
	comp:Paste(tbl)
	local new = comp:FindTool(name)
	if new then
		copyInputs(first, new, t0)
		if flow then
			local x, y = flow:GetPos(first)
			if x then flow:SetPos(new, x, y + 1) end
		end
	end
	comp:Unlock()
	comp:EndUndo(true)

	if not new then msg("Paste failed.") return end
	pcall(function() comp:SetActiveTool(new) end)
	local order = {}
	for i, t in ipairs(sel) do order[i] = t.Name end
	msg("Created " .. name .. ": " .. count .. " shapes, " .. #shapes[1] .. " points, " .. step ..
		" frames apart (frame " .. t0 .. " to " .. (t0 + (count - 1) * step) .. ").")
	msg("Order: " .. table.concat(order, " > "))
end

run()
