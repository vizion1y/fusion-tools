-- Recenter Polygon v1.2  (Comp script)  by vizion1y - coded with Claude
-- Select any number of Polygon masks or sPolygons and run.
-- Can also be called with a tool as argument (used by the Recenter button on the nodes).
-- Moves each shape's Center into the middle of the shape and shifts the points
-- the other way, so the shape stays exactly where it is on screen.
-- Uses the shape at the current frame. Animated shapes and animated Center work:
-- all shape keyframes and all Center keyframes get the same shift.

-- ===================== CONFIGURATION =====================
local MIDDLE = "bbox"   -- "bbox": center of the bounding box
                        -- "centroid": center of area (closed shapes only, open shapes use bbox)
-- =========================================================

local TARGET = ...
local VERSION = "Recenter Polygon v1.2"
local comp = comp or fu:GetCurrentComp()
local SUPPORTED = { PolylineMask = true, sPolygon = true }

local function msg(s) print("[" .. VERSION .. "] " .. s) end

-- ---------- reading ----------

local function pointList(raw)
	local list = {}
	if #raw > 0 then
		for i = 1, #raw do list[i] = raw[i] end
	else
		local keys = {}
		for k in pairs(raw) do if type(k) == "number" then keys[#keys + 1] = k end end
		table.sort(keys)
		for i, k in ipairs(keys) do list[i] = raw[k] end
	end
	return list
end

-- returns sample points along the curve (in the shape's own units)
local function sampleCurve(poly)
	local pts = pointList(poly.Points or {})
	local n = #pts
	local out = {}
	if n == 0 then return out end
	local segs = poly.Closed and n or (n - 1)
	for i = 1, segs do
		local p, q = pts[i], pts[i % n + 1]
		local x0, y0 = p.X or 0, p.Y or 0
		local x1, y1 = x0 + (p.RX or 0), y0 + (p.RY or 0)
		local x3, y3 = q.X or 0, q.Y or 0
		local x2, y2 = x3 + (q.LX or 0), y3 + (q.LY or 0)
		for s = 0, 15 do
			local t = s / 16
			local u = 1 - t
			local a, b, c, d = u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t
			out[#out + 1] = { a * x0 + b * x1 + c * x2 + d * x3, a * y0 + b * y1 + c * y2 + d * y3 }
		end
	end
	if not poly.Closed then
		local l = pts[n]
		out[#out + 1] = { l.X or 0, l.Y or 0 }
	end
	if n == 1 then out[1] = { pts[1].X or 0, pts[1].Y or 0 } end
	return out
end

-- middle of the shape; xs = aspect factor so centroid is measured in square units
local function middle(poly, xs)
	local s = sampleCurve(poly)
	if #s == 0 then return nil end
	if MIDDLE == "centroid" and poly.Closed and #s >= 3 then
		local A, cx, cy = 0, 0, 0
		for i = 1, #s do
			local p, q = s[i], s[i % #s + 1]
			local px, qx = p[1] * xs, q[1] * xs
			local cr = px * q[2] - qx * p[2]
			A = A + cr
			cx = cx + (px + qx) * cr
			cy = cy + (p[2] + q[2]) * cr
		end
		if math.abs(A) > 1e-12 then
			return cx / (3 * A) / xs, cy / (3 * A)
		end
	end
	local minx, miny, maxx, maxy = math.huge, math.huge, -math.huge, -math.huge
	for _, p in ipairs(s) do
		if p[1] < minx then minx = p[1] end
		if p[1] > maxx then maxx = p[1] end
		if p[2] < miny then miny = p[2] end
		if p[2] > maxy then maxy = p[2] end
	end
	return (minx + maxx) / 2, (miny + maxy) / 2
end

local function isAnimated(tool, id)
	local inp = tool[id]
	return inp ~= nil and inp:GetConnectedOutput() ~= nil
end

-- ---------- animated Center ----------

local function usageCount(tool)
	local n = 0
	for _, o in pairs(tool:GetOutputList()) do
		for _ in pairs(o:GetConnectedInputs() or {}) do n = n + 1 end
	end
	return n
end

-- checks whether Center can be shifted; returns kind, modifier (or nil, reason)
local function centerKind(tool)
	local out = tool.Center:GetConnectedOutput()
	if not out then return "static" end
	local m = out:GetTool()
	local mid = m:GetAttrs().TOOLS_RegID
	if usageCount(m) > 1 then return nil, "its Center path also drives other nodes" end
	if mid == "PolyPath" then
		if m.Center:GetConnectedOutput() then return nil, "the path's own Center is animated" end
		return "polypath", m
	elseif mid == "XYPath" then
		for _, id in ipairs({ "X", "Y" }) do
			local o = m[id]:GetConnectedOutput()
			if o and o:GetTool():GetAttrs().TOOLS_RegID ~= "BezierSpline" then
				return nil, "Center " .. id .. " is driven by something other than keyframes"
			end
		end
		return "xypath", m
	end
	return nil, "Center is connected to " .. tostring(mid) .. " (not supported)"
end

local function shiftSpline(spline, d)
	local st = spline:SaveSettings()
	local kfs = st.Tools[spline.Name].KeyFrames
	for k, kf in pairs(kfs) do
		if type(k) == "number" and type(kf) == "table" then
			kf[1] = (kf[1] or 0) + d
			if kf.LH then kf.LH[2] = (kf.LH[2] or 0) + d end
			if kf.RH then kf.RH[2] = (kf.RH[2] or 0) + d end
		end
	end
	spline:LoadSettings(st)
end

local function shiftCenter(tool, kind, m, dx, dy, t)
	if kind == "static" or kind == "polypath" then
		local target = (kind == "static") and tool or m
		local c = target:GetInput("Center", t)
		target:SetInput("Center", { (c[1] or c.X) + dx, (c[2] or c.Y) + dy })
	else
		for id, d in pairs({ X = dx, Y = dy }) do
			local o = m[id]:GetConnectedOutput()
			if o then shiftSpline(o:GetTool(), d)
			else m:SetInput(id, (m:GetInput(id, t) or 0) + d) end
		end
	end
end

-- ---------- writing a static shape ----------
-- Writing via LoadSettings would rebuild connected modifiers, and SetInput empties the shape,
-- so the new shape is passed through a temporary one-keyframe spline that Fusion removes on disconnect.

local function f6(v) return string.format("%.6f", v or 0) end

local function polyText(poly)
	local parts = {}
	for i, p in ipairs(pointList(poly.Points or {})) do
		parts[i] = "{ " .. (p.Linear and "Linear = true, " or "") ..
			"X = " .. f6(p.X) .. ", Y = " .. f6(p.Y) ..
			", LX = " .. f6(p.LX) .. ", LY = " .. f6(p.LY) ..
			", RX = " .. f6(p.RX) .. ", RY = " .. f6(p.RY) .. " }"
	end
	return "Polyline { Closed = " .. tostring(poly.Closed == true) .. ", Points = { " .. table.concat(parts, ", ") .. " } }"
end

local function writeStatic(tool, poly, t)
	local name, i = "RecenterTmpSpline", 1
	while comp:FindTool(name) do name = "RecenterTmpSpline" .. i; i = i + 1 end
	comp:Paste(bmd.readstring("{ Tools = ordered() { " .. name .. " = BezierSpline { KeyFrames = { [" ..
		t .. "] = { 0, Value = " .. polyText(poly) .. " } } } } }"))
	local tmp = comp:FindTool(name)
	if not tmp then error("couldn't create the temporary spline") end
	tool:ConnectInput("Polyline", tmp)
	tool:ConnectInput("Polyline", nil)
	local left = comp:FindTool(name)
	if left then left:Delete() end
end

-- ---------- main ----------

local function recenter(tool, t)
	local id = tool:GetAttrs().TOOLS_RegID
	if not SUPPORTED[id] then return false, "not a Polygon mask or sPolygon" end
	for _, c in ipairs({ "Size", "ZRotation" }) do
		if isAnimated(tool, c) then return false, c .. " is animated or connected (not supported yet)" end
	end
	local kind, mod = centerKind(tool)
	if not kind then return false, mod end
	local xr, yr = tool:GetInput("XRotation", t) or 0, tool:GetInput("YRotation", t) or 0
	if math.abs(xr) > 1e-6 or math.abs(yr) > 1e-6 then
		return false, "X/Y Rotation is not 0 (not supported yet)"
	end

	-- Polygon masks use 0-1 on both frame axes; sPolygons already use square units
	local aspect = 1
	if id == "PolylineMask" then
		local w = tonumber(comp:GetPrefs("Comp.FrameFormat.Width")) or 1920
		local h = tonumber(comp:GetPrefs("Comp.FrameFormat.Height")) or 1080
		if h > 0 then aspect = w / h end
	end

	local st = tool:SaveSettings()
	local inp = st.Tools[tool.Name].Inputs.Polyline
	if not inp then return false, "no shape found" end

	-- shape at the current frame decides the middle
	local splineTool, splineSt, current
	if inp.SourceOp then
		splineTool = comp:FindTool(inp.SourceOp)
		splineSt = splineTool and splineTool:SaveSettings()
		local kfs = splineSt and splineSt.Tools[inp.SourceOp].KeyFrames
		if not kfs then return false, "couldn't read the shape keyframes" end
		local before, after
		for k, kf in pairs(kfs) do
			if type(k) == "number" and type(kf) == "table" and kf.Value then
				if k <= t then
					if not before or k > before then before = k end
				elseif not after or k < after then after = k end
			end
		end
		local key = before or after
		if not key then return false, "no shape keyframes" end
		current = kfs[key].Value
		local ok, r = pcall(function() return tool:GetBezierPolyline(t) end)
		if ok and type(r) == "table" and r.Value and r.Value.Points then current = r.Value end
	else
		current = inp.Value
	end
	if not current or not current.Points then return false, "no shape found" end

	local mx, my = middle(current, aspect)
	if not mx then return false, "shape has no points" end
	if math.abs(mx) < 1e-9 and math.abs(my) < 1e-9 then return true, "already centered" end

	-- where that middle point currently sits on screen, relative to Center
	local size = tool:GetInput("Size", t) or 1
	local ang = math.rad(tool:GetInput("ZRotation", t) or 0)
	local vx, vy = mx * aspect * size, my * size
	local wx = (vx * math.cos(ang) - vy * math.sin(ang)) / aspect
	local wy = vx * math.sin(ang) + vy * math.cos(ang)

	local function shift(poly)
		for _, p in ipairs(pointList(poly.Points or {})) do
			p.X = (p.X or 0) - mx
			p.Y = (p.Y or 0) - my
		end
	end

	if splineTool then
		for k, kf in pairs(splineSt.Tools[inp.SourceOp].KeyFrames) do
			if type(k) == "number" and type(kf) == "table" and kf.Value then shift(kf.Value) end
		end
		splineTool:LoadSettings(splineSt)
	else
		shift(inp.Value)
		writeStatic(tool, inp.Value, t)
	end
	shiftCenter(tool, kind, mod, wx, wy, t)
	return true, "done"
end

local function run()
	if not comp then msg("No comp open.") return end
	local sel = {}
	if type(TARGET) == "userdata" or (type(TARGET) == "table" and TARGET.GetAttrs) then
		sel[1] = TARGET
	else
		for _, t in pairs(comp:GetToolList(true)) do sel[#sel + 1] = t end
	end
	if #sel == 0 then msg("Select one or more Polygon masks or sPolygons.") return end

	local t = comp.CurrentTime
	local done, skipped = 0, 0
	comp:StartUndo("Recenter Polygon")
	comp:Lock()
	for _, tool in ipairs(sel) do
		local ok, success, reason = pcall(recenter, tool, t)
		if ok and success then
			done = done + 1
		else
			skipped = skipped + 1
			msg("Skipped " .. tool.Name .. ": " .. tostring(ok and reason or success))
		end
	end
	comp:Unlock()
	comp:EndUndo(true)
	msg("Recentered " .. done .. " shape(s)" .. (skipped > 0 and (", skipped " .. skipped) or "") .. " (" .. MIDDLE .. ").")
end

run()
