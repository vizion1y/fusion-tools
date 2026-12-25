--[[
Text to Shape v0.6  (2026-12-25; called Glyph Outliner until v0.5.2)

Turns the selected Text+ or sText into editable letter outlines read straight from the
font file (no tracing): TrueType (.ttf, quadratic curves converted exactly to
cubic, including the named styles of variable fonts) and OpenType CFF / CFF2 (.otf, static and variable, cubic curves 1:1), with the font's own advance
widths and kerning (kern table and GPOS). Plain Lua for Windows, Mac and Linux: Fusion says which file
belongs to a font. Tested on Windows only; the Mac and Linux parts have not run on those systems yet.

Output: one sPolygon per contour, holes cut with sBoolean. Each contour's Offset
(Center) sits on its letter's centre and its points are around it, so Size/Rotation
turn the letter in place. Each enabled Shading Element becomes its own styled branch
of that letter. A Text+ ends in an sRender; an sText ends in a shape, like sText itself.

Nodes are laid out in the flow under the Text+: one pillar per letter, contours at
the bottom, flowing up into one sMerge per shading element, centred above the pillars,
and from there into the sRender. Only adds nodes; the
Text+ is left alone.
Everything is frozen at the current frame. Run from Workspace > Scripts > Comp
with a Text+ or sText selected.

Matched (checked against Text+ in Resolve 21.1): Font/Style, Size, Character
Spacing, Line Spacing, multiple lines, H/V anchors (lines align with the H
anchor), Center, layout Angle Z, font kerning (as Text+ applies it), Word
Spacing, the Characters / Words / Lines transforms (offset, pivot, angle Z,
shear, size), Shading Elements by their Appearance: Text Fill (colour, offset)
and Text Outline (thickness, join), and Character Level Styling for font,
style, size, character/word/line transforms, spacing and the shading elements
(on/off, appearance, colour, opacity, thickness, offset).
Border Fill / Border Outline at Character, Word, Line and Text level with
Extend H/V and Round. Element offset / pivot / rotation / shear / size, Outside
Only, opacity, tabs, Write On, Layout Size / Pivot.
3D at every level (Angle X/Y, rotation order, Offset / Pivot / Center Z, Perspective), baked into
the points as they look from the front. Outlines
with Adapt to Perspective become the exact warped shape.
Vector only: softness/glow are never converted (soft edges become hard).
Underline and strikeout, dashed and dotted outlines (one shape per letter), Circle and
Path layouts, manual kerning and positioning, Text Box (wrap, clip, justify), Force
Monospaced, and Followers (every letter frozen at its own delayed time).
Not converted (a note is printed): image and gradient fills (solid colour instead),
random Follower orders (used left to right). Long
Miter spikes are cropped by Text+ but complete here.

Text+ layout constants were measured against Text+ in Resolve 21.1: scale = 0.8 * Size / (hhea ascent + descent) in units of
the Text+ width, line advance = 0.8 * Size * Line Spacing, tracking adds
(Character Spacing - 1) * Size between characters.
]]

local VERSION = "0.6"

-- ===========================================================================
-- binary helpers (0-based offsets into a Lua string)
-- ===========================================================================
local byte, sub, floor, abs = string.byte, string.sub, math.floor, math.abs

local function U8(s, o) return byte(s, o + 1) end
local function U16(s, o) local a, b = byte(s, o + 1, o + 2); return a * 256 + b end
local function S16(s, o) local v = U16(s, o); if v >= 32768 then v = v - 65536 end; return v end
local function U32(s, o) local a, b, c, d = byte(s, o + 1, o + 4); return ((a * 256 + b) * 256 + c) * 256 + d end
local function S32(s, o) local v = U32(s, o); if v >= 2147483648 then v = v - 4294967296 end; return v end
local function TAG(s, o) return sub(s, o + 1, o + 4) end
local function F2DOT14(s, o) return S16(s, o) / 16384 end

local function readFile(path, offset, len)
	local f = io.open(path, "rb")
	if not f then return nil end
	if offset then f:seek("set", offset) end
	local d = len and f:read(len) or f:read("*a")
	f:close()
	return d
end

local function utf8char(c)
	if c < 0x80 then return string.char(c)
	elseif c < 0x800 then return string.char(0xC0 + floor(c / 64), 0x80 + c % 64)
	elseif c < 0x10000 then return string.char(0xE0 + floor(c / 4096), 0x80 + floor(c / 64) % 64, 0x80 + c % 64)
	else return string.char(0xF0 + floor(c / 262144), 0x80 + floor(c / 4096) % 64, 0x80 + floor(c / 64) % 64, 0x80 + c % 64) end
end

local function utf16be(raw)
	local out, i = {}, 1
	while i < #raw do
		local c = byte(raw, i) * 256 + byte(raw, i + 1); i = i + 2
		if c >= 0xD800 and c <= 0xDBFF and i < #raw then
			local d = byte(raw, i) * 256 + byte(raw, i + 1); i = i + 2
			c = 0x10000 + (c - 0xD800) * 1024 + (d - 0xDC00)
		end
		out[#out + 1] = utf8char(c)
	end
	return table.concat(out)
end

-- UTF-8 string -> list of code points
local function codepoints(str)
	local cps, i, n = {}, 1, #str
	while i <= n do
		local c = byte(str, i)
		local cp, len
		if c < 0x80 then cp, len = c, 1
		elseif c >= 0xF0 then cp, len = c % 8, 4
		elseif c >= 0xE0 then cp, len = c % 16, 3
		elseif c >= 0xC0 then cp, len = c % 32, 2
		else cp, len = 0xFFFD, 1 end
		for k = 1, len - 1 do
			local cc = byte(str, i + k) or 0x80
			cp = cp * 64 + cc % 64
		end
		cps[#cps + 1] = cp
		i = i + len
	end
	return cps
end

-- ===========================================================================
-- font lookup: Fusion's own font list says which file belongs to a family and style (the same on
-- Windows, Mac and Linux). Only if it has no answer are the font folders searched, with an index
-- of the names in every font file, cached in Temp
-- ===========================================================================
local PLATFORM = FuPLATFORM_WINDOWS and "Windows" or FuPLATFORM_MAC and "Mac" or FuPLATFORM_LINUX and "Linux"
	or (jit and ({ Windows = "Windows", OSX = "Mac" })[jit.os]) or (package.config:sub(1, 1) == "\\" and "Windows") or "Linux"

-- where each font starts in a file: a plain font, a collection (.ttc) or a Mac .dfont (fonts
-- inside a resource file, whose table offsets count from the font instead of the file).
-- read(offset, length) returns bytes; result: list of { at = table directory, org = offset origin }
local function fontStarts(read)
	local h = read(0, 16)
	if not h or #h < 12 then return {} end
	local tag, out = TAG(h, 0), {}
	if tag == "ttcf" then
		local n = U32(h, 8)
		local d = read(12, 4 * n) or ""
		for i = 0, floor(#d / 4) - 1 do out[#out + 1] = { at = U32(d, i * 4), org = 0 } end
		return out
	end
	if tag == "\0\1\0\0" or tag == "OTTO" or tag == "true" or #h < 16 then return { { at = 0, org = 0 } } end
	local dataOff, mapOff, mapLen = U32(h, 0), U32(h, 4), U32(h, 12)
	if dataOff < 16 or mapOff < 16 or mapLen < 30 or mapLen > 16777216 then return out end
	local m = read(mapOff, mapLen)
	if not m or #m < mapLen then return out end
	pcall(function()
		local types = U16(m, 24)
		for i = 0, U16(m, types) do
			local r = types + 2 + i * 8
			if TAG(m, r) == "sfnt" then
				local refs = types + U16(m, r + 6)
				for k = 0, U16(m, r + 4) do
					local at = dataOff + U32(m, refs + k * 12 + 4) % 16777216 + 4 -- skips the length
					out[#out + 1] = { at = at, org = at }
				end
			end
		end
	end)
	return out
end

local function tableDirFromFile(f, start)
	f:seek("set", start.at)
	local h = f:read(12)
	if not h or #h < 12 then return nil end
	local n = U16(h, 4)
	local d = f:read(16 * n)
	if not d or #d < 16 * n then return nil end
	local t = {}
	for i = 0, n - 1 do
		local r = i * 16
		t[TAG(d, r)] = { off = start.org + U32(d, r + 8), len = U32(d, r + 12) }
	end
	return t
end

local function namesFromBlock(s, o, extra)
	-- s: string holding the name table at offset o; extra: set of more name ids to read
	local count, strOff = U16(s, o + 2), o + U16(s, o + 4)
	-- Mac names split family and style differently ("LEMON MILK" + "Bold" next to the Windows
	-- names "LEMON MILK Bold" + "Regular"); mixing both sets matches the wrong weight, so they
	-- stay apart: the Windows names come first, the Mac names second
	local names, mac, hasWin = {}, {}, false
	for i = 0, count - 1 do
		local r = o + 6 + i * 12
		local pid, eid, lid, nid, len, noff = U16(s, r), U16(s, r + 2), U16(s, r + 4), U16(s, r + 6), U16(s, r + 8), U16(s, r + 10)
		if nid == 1 or nid == 2 or nid == 4 or nid == 16 or nid == 17 or (extra and extra[nid]) then
			local raw = sub(s, strOff + noff + 1, strOff + noff + len)
			local str
			if pid == 3 or pid == 0 then str = utf16be(raw) elseif pid == 1 and eid == 0 then str = raw end
			if str and str ~= "" then
				local set = (pid == 1) and mac or names
				if pid ~= 1 and nid == 1 then hasWin = true end
				set[nid] = set[nid] or {}
				set[nid][#set[nid] + 1] = str
			end
		end
	end
	if not hasWin then return mac end
	return names, next(mac) and mac or nil
end

-- named styles of a variable font (fvar): list of { nid, coords }
local function fvarInstances(d)
	local axOff, axN, axSize, n, size = U16(d, 4), U16(d, 8), U16(d, 10), U16(d, 12), U16(d, 14)
	local out, ids = {}, {}
	for i = 0, n - 1 do
		local r = axOff + axN * axSize + i * size
		local nid, coords = U16(d, r), {}
		for a = 0, axN - 1 do coords[a + 1] = S32(d, r + 4 + a * 4) / 65536 end
		out[#out + 1] = { nid = nid, coords = coords }
		ids[nid] = true
	end
	return out, ids
end

local function fontNamesInFile(path)
	local f = io.open(path, "rb")
	if not f then return nil end
	local starts = fontStarts(function(o, n) f:seek("set", o); return f:read(n) end)
	local faces = {}
	for idx, start in ipairs(starts) do
		local t = tableDirFromFile(f, start)
		if t and t.name then
			f:seek("set", t.name.off)
			local nd = f:read(t.name.len)
			if nd and #nd == t.name.len then
				local insts, ids
				if t.fvar then
					f:seek("set", t.fvar.off)
					local vd = f:read(t.fvar.len)
					local okv, a, b = pcall(fvarInstances, vd or "")
					if okv then insts, ids = a, b end
				end
				local ok, names, mac = pcall(namesFromBlock, nd, 0, ids)
				if ok then
					local face = { index = idx - 1, names = names, mac = mac }
					if insts then
						face.styles = {}
						for _, it in ipairs(insts) do
							local nm = names[it.nid] or (mac and mac[it.nid])
							if nm then face.styles[#face.styles + 1] = { names = nm, coords = it.coords } end
						end
					end
					faces[#faces + 1] = face
				end
			end
		end
	end
	f:close()
	return faces
end

local function fusionApp() return app or fu or (comp and comp.GetApp and comp:GetApp()) end

-- the folders Fusion itself reads fonts from (its "Fonts:" path), then the usual ones of the system
local function fontDirs()
	local sep = PLATFORM == "Windows" and "\\" or "/"
	local dirs, seen = {}, {}
	local function add(d)
		if not d or d == "" then return end
		if not d:match("[/\\]$") then d = d .. sep end
		local key = PLATFORM == "Linux" and d or d:lower()
		if not seen[key] then seen[key] = true; dirs[#dirs + 1] = d end
	end
	pcall(function() for _, d in ipairs(fusionApp():MapPathSegments("Fonts:")) do add(d) end end)
	local home = os.getenv("HOME")
	if PLATFORM == "Windows" then
		add((os.getenv("WINDIR") or "C:\\Windows") .. "\\Fonts")
		local la = os.getenv("LOCALAPPDATA")
		if la then add(la .. "\\Microsoft\\Windows\\Fonts") end
	elseif PLATFORM == "Mac" then
		if home then add(home .. "/Library/Fonts") end
		add("/Library/Fonts"); add("/Network/Library/Fonts"); add("/System/Library/Fonts")
		-- fonts macOS downloads on demand
		for _, e in ipairs(bmd.readdir("/System/Library/AssetsV2/*") or {}) do
			if e.IsDir and (e.Name or ""):match("^com_apple_MobileAsset_Font") then add("/System/Library/AssetsV2/" .. e.Name) end
		end
	else
		local data = os.getenv("XDG_DATA_HOME") or (home and home .. "/.local/share")
		if data then add(data .. "/fonts") end
		if home then add(home .. "/.fonts") end
		for d in (os.getenv("XDG_DATA_DIRS") or "/usr/local/share:/usr/share"):gmatch("[^:]+") do add((d:gsub("/$", "")) .. "/fonts") end
		add("/usr/local/share/fonts"); add("/usr/share/fonts"); add("/usr/share/X11/fonts")
	end
	return dirs
end

local function cachePath()
	local dir
	pcall(function() dir = (comp or fusionApp()):MapPath("Temp:/GlyphOutliner/") end)
	if not dir then
		if PLATFORM == "Windows" then dir = (os.getenv("TEMP") or ".") .. "\\GlyphOutliner\\"
		else dir = (os.getenv("TMPDIR") or "/tmp"):gsub("/$", "") .. "/GlyphOutliner/" end
	end
	bmd.createdir(dir)
	return dir .. "fontindex.lua"
end

local INDEX_VERSION = 4 -- 2: named styles of variable fonts, 3: Windows names only, 4: Mac names kept apart
local FONT_EXT = { ttf = true, otf = true, ttc = true, otc = true, dfont = true }
local function buildFontIndex()
	local cache = {}
	local cp = cachePath()
	local old = nil
	if bmd.readfile and bmd.fileexists(cp) then
		local ok, r = pcall(bmd.readfile, cp)
		if ok and type(r) == "table" and r.version == INDEX_VERSION then old = r end
	end
	if old then cache = old.files or {} end
	local files, changed = {}, false
	-- Mac and Linux keep fonts in folders inside the font folders; the depth stops link loops
	local function scan(dir, depth)
		for _, e in ipairs(bmd.readdir(dir .. "*") or {}) do
			local name = e.Name or ""
			if e.IsDir then
				if depth > 0 and name ~= "" and name:sub(1, 1) ~= "." then scan(dir .. name .. "/", depth - 1) end
			elseif FONT_EXT[name:lower():match("%.(%w+)$") or ""] then
				local path = dir .. name
				local key = PLATFORM == "Linux" and path or path:lower()
				local c = cache[key]
				if files[key] then -- already read through another folder
				elseif c and c.size == e.Size and c.time == e.WriteTime then
					files[key] = c
				else
					local ok, faces = pcall(fontNamesInFile, path)
					files[key] = { path = path, size = e.Size, time = e.WriteTime, faces = ok and faces or {} }
					changed = true
				end
			end
		end
	end
	for _, dir in ipairs(fontDirs()) do scan(dir, PLATFORM == "Windows" and 0 or 5) end
	if changed or not old then
		if bmd.writefile then pcall(bmd.writefile, cp, { version = INDEX_VERSION, files = files }) end
	end
	return files
end

local function lowerSet(list)
	local s = {}
	for _, v in ipairs(list or {}) do s[(v:lower():gsub("^%s+", ""):gsub("%s+$", ""))] = true end
	return s
end

-- how well one set of names fits (nil = not at all): 3 family and style, 2 full name, 1 only the family
local function scoreNames(n, family, style)
	local fam1, sty2 = lowerSet(n[1]), lowerSet(n[2])
	local fam16, sty17 = lowerSet(n[16]), lowerSet(n[17])
	local full = lowerSet(n[4])
	if (fam16[family] and sty17[style]) or (fam1[family] and sty2[style]) then return 3, true end
	local inFamily = fam16[family] or fam1[family]
	if full[family .. " " .. style] or (style == "regular" and full[family]) then return 2, inFamily end
	if inFamily and (sty2["regular"] or sty17["regular"]) then return 1, true end
	return nil, inFamily
end

-- how well a font fits, plus the axis values when it's a named style of a variable font.
-- anyFamily: the file is known to be right, so its named styles count whatever the family is called
local function scoreFace(face, family, style, anyFamily)
	local score, inFamily = scoreNames(face.names or {}, family, style)
	if face.mac and PLATFORM ~= "Windows" then
		local s2, in2 = scoreNames(face.mac, family, style)
		if s2 and s2 > (score or 0) then score = s2 end
		inFamily = inFamily or in2
	end
	-- a variable font lists its named styles under its family; they win over the
	-- file's own style name, which can name a different default (Noto Sans Hebrew)
	if face.styles and (inFamily or anyFamily) then
		for _, st in ipairs(face.styles) do
			if lowerSet(st.names)[style] then return 4, st.coords end
		end
	end
	return score
end

-- Fusion's font list: { family = { style = path } }
local fusionFonts
local function fusionFontPath(family, style)
	if fusionFonts == nil then
		local ok, l = pcall(function() return fusionApp().FontManager:GetFontList() end)
		fusionFonts = ok and type(l) == "table" and l or false
	end
	if not fusionFonts then return nil end
	local function pick(t, want)
		if type(t) ~= "table" then return nil end
		if t[want] ~= nil then return t[want] end
		for k, v in pairs(t) do if type(k) == "string" and k:lower() == want:lower() then return v end end
	end
	local path = pick(pick(fusionFonts, family), style)
	return type(path) == "string" and path or nil
end

-- the font inside a file that Fusion named for this family and style
local function faceInFile(path, family, style)
	local ok, faces = pcall(fontNamesInFile, path)
	if not ok or not faces or #faces == 0 then return nil end
	local best, bestScore, coords
	for _, face in ipairs(faces) do
		local s, c = scoreFace(face, family, style, true)
		if s and (not bestScore or s > bestScore) then best, bestScore, coords = face, s, c end
	end
	if #faces > 1 and (not bestScore or bestScore < 2) then
		-- a collection whose names don't fit exactly: the font with this style name
		for _, face in ipairs(faces) do
			local n, m = face.names or {}, face.mac or {}
			if lowerSet(n[17])[style] or lowerSet(n[2])[style] or lowerSet(m[17])[style] or lowerSet(m[2])[style] then return face.index, 3 end
		end
		return nil
	end
	best = best or faces[1]
	return best.index, math.max(bestScore or 3, 3), coords -- Fusion chose the file, so it is the right style
end

-- returns path, face index (for collections), score, axis values (named style of a variable font)
local function findFont(family, style)
	family = family or ""
	style = (style or "Regular"):gsub("^%s+", ""):gsub("%s+$", "")
	local path = fusionFontPath(family, style)
	family, style = family:lower(), style:lower()
	if path then
		local index, score, coords = faceInFile(path, family, style)
		if index then return path, index, score, coords end
	end
	local best, bestScore
	for _, file in pairs(buildFontIndex()) do
		for _, face in ipairs(file.faces or {}) do
			local score, coords = scoreFace(face, family, style)
			-- same score (a font installed twice): always the same file, not whichever comes first
			if score and (not bestScore or score > bestScore or (score == bestScore and file.path < best[1])) then best, bestScore = { file.path, face.index, coords }, score end
		end
	end
	if best then return best[1], best[2], bestScore, best[3] end
	return nil, nil, nil
end

-- ===========================================================================
-- font parsing
-- ===========================================================================
local Font = {}
Font.__index = Font

local fontCache = {}

function Font.load(path, faceIndex, coords)
	local key = path .. "|" .. tostring(faceIndex or 0) .. "|" .. table.concat(coords or {}, ",")
	if fontCache[key] then return fontCache[key] end
	local s = readFile(path)
	if not s then return nil, "can't read " .. path end
	local start = fontStarts(function(o, n) return sub(s, o + 1, o + n) end)[(faceIndex or 0) + 1]
	if not start then return nil, "can't use the font format of " .. path end
	local base = start.at
	local n = U16(s, base + 4)
	local t = {}
	for i = 0, n - 1 do
		local r = base + 12 + i * 16
		t[TAG(s, r)] = { off = start.org + U32(s, r + 8), len = U32(s, r + 12) }
	end
	for _, tag in ipairs({ "head", "hhea", "maxp", "hmtx", "cmap" }) do
		if not t[tag] then return nil, "no " .. tag .. " table in " .. path end
	end
	local F = setmetatable({ s = s, t = t, path = path }, Font)
	local head, hhea = t.head.off, t.hhea.off
	F.upm = U16(s, head + 18)
	F.locFormat = S16(s, head + 50)
	F.ascent = S16(s, hhea + 4)
	F.descent = S16(s, hhea + 6)
	F.numHMetrics = U16(s, hhea + 34)
	F.numGlyphs = U16(s, t.maxp.off + 4)
	F.isCFF2 = t.CFF2 ~= nil and not t["CFF "] and not t.glyf
	F.isCFF = t["CFF "] ~= nil or F.isCFF2
	if not F.isCFF and not t.glyf then
		return nil, "no TrueType or CFF outlines in " .. path
	end
	if t.fvar and coords then F:setVariation(coords) end
	F:initCmap()
	if F.isCFF2 then F:initCFF2() elseif F.isCFF then F:initCFF() end
	F:initKerning()
	F.glyphCache = {}
	fontCache[key] = F
	return F
end

function Font:advance(g)
	local s, h = self.s, self.t.hmtx.off
	local r = U16(s, h + math.min(g, self.numHMetrics - 1) * 4)
	if self.vc then
		if self.t.HVAR then r = floor(r + self:hvarDelta(g) + 0.5)
		elseif self.t.gvar then
			local _, ph = self:glyfContours(g)
			if ph then r = floor(r + ph[2] - ph[1] + 0.5) end
		end
	end
	return r
end

-- ---------- variable fonts ----------
-- Axis values of a named style -> normalized coordinates (fvar + avar), then
-- gvar moves the outline points and HVAR the advance widths.
function Font:setVariation(coords)
	local s, fv = self.s, self.t.fvar.off
	local axOff, n, size = fv + U16(s, fv + 4), U16(s, fv + 8), U16(s, fv + 10)
	local av = self.t.avar and self.t.avar.off
	local ap = av and av + 8
	local vc, any = {}, false
	for i = 0, n - 1 do
		local r = axOff + i * size
		local mn, df, mx = S32(s, r + 4) / 65536, S32(s, r + 8) / 65536, S32(s, r + 12) / 65536
		local v = math.max(mn, math.min(mx, coords[i + 1] or df))
		if v < df then v = (df > mn) and (v - df) / (df - mn) or 0
		elseif v > df then v = (mx > df) and (v - df) / (mx - df) or 0
		else v = 0 end
		if ap and i < U16(s, av + 6) then
			local m = U16(s, ap)
			local pf, pt = nil, nil
			for k = 0, m - 1 do
				local f, t = F2DOT14(s, ap + 2 + k * 4), F2DOT14(s, ap + 4 + k * 4)
				if v == f then v = t; break end
				if v < f then
					if pf then v = pt + (t - pt) * (v - pf) / (f - pf) else v = v + t - f end
					break
				end
				if k == m - 1 then v = v + t - f end
				pf, pt = f, t
			end
			ap = ap + 2 + m * 4
		end
		v = floor(v * 16384 + 0.5) / 16384
		if v ~= 0 then any = true end
		vc[i + 1] = v
	end
	if any then self.vc = vc end -- all zero = the default outlines
end

-- how strongly one region applies at coordinate v (0..1)
local function axisScalar(v, st, pk, en)
	if pk == 0 or v == pk then return 1 end
	if v <= st or v >= en then return 0 end
	if v < pk then return (v - st) / (pk - st) end
	return (en - v) / (en - pk)
end

-- how strongly region i of the region list at rl applies at the current axis values
function Font:regionScalar(rl, i)
	local s, vc = self.s, self.vc
	local axes, sc = U16(s, rl), 1
	local r = rl + 4 + i * axes * 6
	for a = 0, axes - 1 do
		sc = sc * axisScalar(vc and vc[a + 1] or 0, F2DOT14(s, r + a * 6), F2DOT14(s, r + a * 6 + 2), F2DOT14(s, r + a * 6 + 4))
		if sc == 0 then break end
	end
	return sc
end

-- delta from an ItemVariationStore
function Font:storeDelta(store, outer, inner)
	local s = self.s
	if outer >= U16(s, store + 6) then return 0 end
	local d = store + U32(s, store + 8 + outer * 4)
	local items, wc, rn = U16(s, d), U16(s, d + 2), U16(s, d + 4)
	if inner >= items then return 0 end
	local long = wc >= 32768
	wc = wc % 32768
	local big, small = long and 4 or 2, long and 2 or 1
	local p = d + 6 + rn * 2 + inner * (wc * big + (rn - wc) * small)
	local rl = store + U32(s, store + 2)
	local v = 0
	for k = 0, rn - 1 do
		local dv
		if k < wc then dv = long and S32(s, p) or S16(s, p); p = p + big
		elseif long then dv = S16(s, p); p = p + 2
		else dv = U8(s, p); if dv >= 128 then dv = dv - 256 end; p = p + 1 end
		if dv ~= 0 then
			v = v + dv * self:regionScalar(rl, U16(s, d + 6 + k * 2))
		end
	end
	return v
end

function Font:hvarDelta(g)
	local s, h = self.s, self.t.HVAR.off
	local outer, inner = 0, g
	local mo = U32(s, h + 8)
	if mo ~= 0 then
		local m = h + mo
		local ef = U8(s, m + 1)
		local n, base
		if U8(s, m) == 0 then n, base = U16(s, m + 2), m + 4 else n, base = U32(s, m + 2), m + 6 end
		local esz, bits = floor(ef / 16) % 4 + 1, ef % 16 + 1
		local p, v = base + math.min(g, n - 1) * esz, 0
		for k = 0, esz - 1 do v = v * 256 + U8(s, p + k) end
		outer, inner = floor(v / 2 ^ bits), v % 2 ^ bits
	end
	return self:storeDelta(h + U32(s, h + 4), outer, inner)
end

-- underline / strikeout bar in font units: top edge, thickness (post and OS/2 tables, plus
-- MVAR for variable styles). Text+ hangs the bar from that position (measured)
function Font:lineMetrics(what)
	local s, t = self.s, self.t
	local top, size, tagT, tagS
	if what == "Underline" then
		if not t.post then return nil end
		top, size, tagT, tagS = S16(s, t.post.off + 8), S16(s, t.post.off + 10), "undo", "unds"
	else
		if not t["OS/2"] then return nil end
		top, size, tagT, tagS = S16(s, t["OS/2"].off + 28), S16(s, t["OS/2"].off + 26), "stro", "strs"
	end
	if self.vc and t.MVAR then
		local m = t.MVAR.off
		local rs, n, store = U16(s, m + 6), U16(s, m + 8), m + U16(s, m + 10)
		for i = 0, n - 1 do
			local r = m + 12 + i * rs
			local tag = TAG(s, r)
			if tag == tagT or tag == tagS then
				local v = floor(self:storeDelta(store, U16(s, r + 4), U16(s, r + 6)) + 0.5)
				if tag == tagT then top = top + v else size = size + v end
			end
		end
	end
	if size <= 0 then return nil end
	return top, size
end

function Font:averageWidth()
	local o = self.t["OS/2"]
	return o and S16(self.s, o.off + 2) or self.upm / 2
end

-- packed point numbers -> list (0-based), nil = all points; plus the next offset
local function packedPoints(s, p)
	local n = U8(s, p); p = p + 1
	if n == 0 then return nil, p end
	if n >= 128 then n = (n - 128) * 256 + U8(s, p); p = p + 1 end
	local pts, v = {}, 0
	while #pts < n do
		local c = U8(s, p); p = p + 1
		for _ = 1, c % 128 + 1 do
			if c >= 128 then v = v + U16(s, p); p = p + 2 else v = v + U8(s, p); p = p + 1 end
			pts[#pts + 1] = v
		end
	end
	return pts, p
end

local function packedDeltas(s, p, n)
	local out = {}
	while #out < n do
		local c = U8(s, p); p = p + 1
		for _ = 1, c % 64 + 1 do
			local v = 0
			if c >= 128 then v = 0
			elseif c >= 64 then v = S16(s, p); p = p + 2
			else v = U8(s, p); p = p + 1; if v >= 128 then v = v - 256 end end
			out[#out + 1] = v
		end
	end
	return out, p
end

-- points a tuple doesn't mention follow their neighbours on the contour
local function interpolateUntouched(d, has, pos, endPts)
	local first = 1
	for _, e in ipairs(endPts) do
		local last = e + 1
		local refs = {}
		for i = first, last do if has[i] then refs[#refs + 1] = i end end
		if #refs > 0 and #refs < last - first + 1 then
			for ri = 1, #refs do
				local a, b = refs[ri], refs[ri % #refs + 1]
				local i = a
				while true do
					i = i + 1
					if i > last then i = first end
					if i == b then break end
					local lo, hi = a, b
					if pos[lo] > pos[hi] then lo, hi = hi, lo end
					local x, x1, x2, d1, d2 = pos[i], pos[lo], pos[hi], d[lo], d[hi]
					if x1 == x2 then d[i] = (d1 == d2) and d1 or 0
					elseif x <= x1 then d[i] = d1
					elseif x >= x2 then d[i] = d2
					else d[i] = d1 + (d2 - d1) * (x - x1) / (x2 - x1) end
				end
			end
		end
		first = last + 1
	end
end

-- summed gvar deltas of glyph g for n points (outline points or components, then the four
-- metric points); endPts only for simple glyphs. Returns dx, dy lists (1-based) or nil
function Font:gvarDeltas(g, n, xs, ys, endPts)
	local gv = self.t.gvar and self.t.gvar.off
	if not gv or not self.vc then return nil end
	local s, vc = self.s, self.vc
	if g >= U16(s, gv + 12) then return nil end
	local long = U16(s, gv + 14) % 2 == 1
	local o0, o1
	if long then o0, o1 = U32(s, gv + 20 + g * 4), U32(s, gv + 24 + g * 4)
	else o0, o1 = U16(s, gv + 20 + g * 2) * 2, U16(s, gv + 22 + g * 2) * 2 end
	if o1 <= o0 then return nil end
	local axes, shared = U16(s, gv + 4), gv + U32(s, gv + 8)
	local b = gv + U32(s, gv + 16) + o0
	local tvc, data = U16(s, b), b + U16(s, b + 2)
	local sharedPts
	if tvc >= 32768 then sharedPts, data = packedPoints(s, data) end
	local sx, sy = {}, {}
	for i = 1, n do sx[i], sy[i] = 0, 0 end
	local p = b + 4
	for _ = 1, tvc % 4096 do
		local size, ti = U16(s, p), U16(s, p + 2); p = p + 4
		local peak
		if ti >= 32768 then peak = p; p = p + axes * 2 else peak = shared + (ti % 4096) * axes * 2 end
		local inter = floor(ti / 16384) % 2 == 1
		local st, en = p, p + axes * 2
		if inter then p = p + axes * 4 end
		local sc = 1
		for a = 0, axes - 1 do
			local pk = F2DOT14(s, peak + a * 2)
			local s0, e0 = math.min(pk, 0), math.max(pk, 0)
			if inter then s0, e0 = F2DOT14(s, st + a * 2), F2DOT14(s, en + a * 2) end
			sc = sc * axisScalar(vc[a + 1] or 0, s0, pk, e0)
			if sc == 0 then break end
		end
		if sc ~= 0 then
			local q, pts = data, sharedPts
			if floor(ti / 8192) % 2 == 1 then pts, q = packedPoints(s, q) end
			local cnt = pts and #pts or n
			local px, py
			px, q = packedDeltas(s, q, cnt)
			py, q = packedDeltas(s, q, cnt)
			local dx, dy = px, py
			if pts then
				dx, dy = {}, {}
				local has = {}
				for i = 1, n do dx[i], dy[i] = 0, 0 end
				for k, pi in ipairs(pts) do if pi < n then dx[pi + 1], dy[pi + 1] = px[k], py[k]; has[pi + 1] = true end end
				if endPts then
					interpolateUntouched(dx, has, xs, endPts)
					interpolateUntouched(dy, has, ys, endPts)
				end
			end
			for i = 1, n do sx[i], sy[i] = sx[i] + dx[i] * sc, sy[i] + dy[i] * sc end
		end
		data = data + size
	end
	return sx, sy
end

-- ---------- cmap ----------
function Font:initCmap()
	local s, o = self.s, self.t.cmap.off
	local n = U16(s, o + 2)
	local best, bestScore
	for i = 0, n - 1 do
		local r = o + 4 + i * 8
		local pid, eid, so = U16(s, r), U16(s, r + 2), U32(s, r + 4)
		local fmt = U16(s, o + so)
		local score
		if fmt == 12 and (pid == 3 and eid == 10 or pid == 0) then score = 4
		elseif fmt == 4 and pid == 3 and eid == 1 then score = 3
		elseif fmt == 4 and pid == 0 then score = 2
		elseif fmt == 4 and pid == 3 and eid == 0 then score = 1
		elseif (fmt == 0 or fmt == 6) and (pid == 0 or pid == 1 and eid == 0) then score = 0.5 end -- old Mac fonts
		if score and (not bestScore or score > bestScore) then best, bestScore = o + so, score end
	end
	self.cmapOff = best
	self.cmapFmt = best and U16(s, best)
	self.cmapMacRoman = bestScore == 0.5
	self.cmapCache = {}
end

-- Mac Roman 128..255 as Unicode
local MAC_ROMAN = codepoints("ÄÅÇÉÑÖÜáàâäãåçéèêëíìîïñóòôöõúùûü†°¢£§•¶ß®©™´¨≠ÆØ∞±≤≥¥µ∂∑∏π∫ªºΩæø¿¡¬√ƒ≈∆«»…\194\160ÀÃÕŒœ–—“”‘’÷◊ÿŸ⁄€‹›ﬁﬂ‡·‚„‰ÂÊÁËÈÍÎÏÌÓÔ\239\163\191ÒÚÛÙıˆ˜¯˘˙˚¸˝˛ˇ")
local toMacRoman = {}
for i, cp in ipairs(MAC_ROMAN) do toMacRoman[cp] = 127 + i end

function Font:glyphIndex(cp)
	local c = self.cmapCache[cp]
	if c then return c end
	local s, b, g = self.s, self.cmapOff, 0
	if b and self.cmapMacRoman then
		local ch = cp < 128 and cp or toMacRoman[cp]
		if ch and self.cmapFmt == 0 then g = U8(s, b + 6 + ch)
		elseif ch and ch >= U16(s, b + 6) and ch < U16(s, b + 6) + U16(s, b + 8) then g = U16(s, b + 10 + (ch - U16(s, b + 6)) * 2) end
	end
	if b and self.cmapFmt == 4 then
		if cp <= 0xFFFF then
			local segX2 = U16(s, b + 6)
			local endO = b + 14
			local startO = endO + segX2 + 2
			local deltaO = startO + segX2
			local rangeO = deltaO + segX2
			local lo, hi = 0, segX2 / 2 - 1
			while lo <= hi do
				local mid = floor((lo + hi) / 2)
				if U16(s, endO + mid * 2) < cp then lo = mid + 1 else hi = mid - 1 end
			end
			local i = lo
			if i < segX2 / 2 then
				local st = U16(s, startO + i * 2)
				if cp >= st then
					local d, ro = U16(s, deltaO + i * 2), U16(s, rangeO + i * 2)
					if ro == 0 then g = (cp + d) % 65536
					else
						local gi = U16(s, rangeO + i * 2 + ro + (cp - st) * 2)
						if gi ~= 0 then g = (gi + d) % 65536 end
					end
				end
			end
		end
	elseif b and self.cmapFmt == 12 then
		local ng = U32(s, b + 12)
		local lo, hi = 0, ng - 1
		while lo <= hi do
			local mid = floor((lo + hi) / 2)
			local r = b + 16 + mid * 12
			local st, en = U32(s, r), U32(s, r + 4)
			if cp < st then hi = mid - 1 elseif cp > en then lo = mid + 1
			else g = U32(s, r + 8) + cp - st; break end
		end
	end
	self.cmapCache[cp] = g
	return g
end

-- ---------- contours ----------
-- A contour is a list of nodes {x, y, ix, iy, ox, oy}; ix/iy is the incoming
-- handle and ox/oy the outgoing handle (absolute font units), nil = straight.

local function closeContour(c)
	if c and #c > 1 then
		local f, l = c[1], c[#c]
		if abs(f.x - l.x) < 1e-6 and abs(f.y - l.y) < 1e-6 then
			f.ix, f.iy = l.ix, l.iy
			c[#c] = nil
		end
	end
end

-- TrueType quadratic contour (points {x, y, on}) -> cubic nodes
local function quadToNodes(pts)
	local n = #pts
	if n == 0 then return nil end
	local seq, start = {}, nil
	if not pts[1].on and pts[n].on then start = n end
	for i = 1, n do if start then break elseif pts[i].on then start = i end end
	if not start then
		local a, b = pts[n], pts[1]
		seq[1] = { x = (a.x + b.x) / 2, y = (a.y + b.y) / 2, on = true }
		for i = 1, n do seq[#seq + 1] = pts[i] end
	else
		for i = 0, n - 1 do seq[#seq + 1] = pts[(start - 1 + i) % n + 1] end
	end
	local nodes = { { x = seq[1].x, y = seq[1].y } }
	local ctrl
	local function quad(q, p)
		local cur = nodes[#nodes]
		cur.ox, cur.oy = cur.x + 2 / 3 * (q.x - cur.x), cur.y + 2 / 3 * (q.y - cur.y)
		nodes[#nodes + 1] = { x = p.x, y = p.y, ix = p.x + 2 / 3 * (q.x - p.x), iy = p.y + 2 / 3 * (q.y - p.y) }
	end
	local m = #seq
	for k = 2, m + 1 do
		local p = (k <= m) and seq[k] or seq[1]
		if p.on then
			if ctrl then quad(ctrl, p); ctrl = nil
			else nodes[#nodes + 1] = { x = p.x, y = p.y } end
		else
			if ctrl then
				quad(ctrl, { x = (ctrl.x + p.x) / 2, y = (ctrl.y + p.y) / 2 })
			end
			ctrl = p
		end
	end
	closeContour(nodes)
	return nodes
end

function Font:locaOffset(g)
	local s, l = self.s, self.t.loca.off
	if self.locFormat == 0 then return U16(s, l + g * 2) * 2 end
	return U32(s, l + g * 4)
end

-- returns the contours and, for variable styles, how far the left and right metric points moved
function Font:glyfContours(g, depth)
	depth = depth or 0
	if depth > 8 or g >= self.numGlyphs then return {} end
	local s = self.s
	local phantom
	local o0, o1 = self:locaOffset(g), self:locaOffset(g + 1)
	if o1 <= o0 then
		local dx = self:gvarDeltas(g, 4, nil, nil, nil)
		return {}, dx and { dx[1], dx[2] }
	end
	local o = self.t.glyf.off + o0
	local nc = S16(s, o)
	local contours = {}
	if nc >= 0 then
		local endPts = {}
		for i = 0, nc - 1 do endPts[i + 1] = U16(s, o + 10 + i * 2) end
		local npts = nc > 0 and endPts[nc] + 1 or 0
		local p = o + 10 + nc * 2
		p = p + 2 + U16(s, p)
		local flags = {}
		while #flags < npts do
			local f = U8(s, p); p = p + 1
			flags[#flags + 1] = f
			if f % 16 >= 8 then -- repeat
				local r = U8(s, p); p = p + 1
				for _ = 1, r do flags[#flags + 1] = f end
			end
		end
		local xs, ys, v = {}, {}, 0
		for i = 1, npts do
			local f = flags[i]
			local short, same = floor(f / 2) % 2 == 1, floor(f / 16) % 2 == 1
			if short then local d = U8(s, p); p = p + 1; v = v + (same and d or -d)
			elseif not same then v = v + S16(s, p); p = p + 2 end
			xs[i] = v
		end
		v = 0
		for i = 1, npts do
			local f = flags[i]
			local short, same = floor(f / 4) % 2 == 1, floor(f / 32) % 2 == 1
			if short then local d = U8(s, p); p = p + 1; v = v + (same and d or -d)
			elseif not same then v = v + S16(s, p); p = p + 2 end
			ys[i] = v
		end
		local vx, vy = self:gvarDeltas(g, npts + 4, xs, ys, endPts)
		if vx then
			for i = 1, npts do xs[i], ys[i] = xs[i] + vx[i], ys[i] + vy[i] end
			phantom = { vx[npts + 1], vx[npts + 2] }
		end
		local first = 1
		for c = 1, nc do
			local pts = {}
			for i = first, endPts[c] + 1 do pts[#pts + 1] = { x = xs[i], y = ys[i], on = flags[i] % 2 == 1 } end
			first = endPts[c] + 2
			local nodes = quadToNodes(pts)
			if nodes and #nodes >= 2 then contours[#contours + 1] = nodes end
		end
	else
		local p = o + 10
		local vx, vy, comp_i = nil, nil, 0
		if self.vc then
			-- count the components first: each one is a "point" in gvar
			local q, n, fl = p, 0, 0
			repeat
				fl = U16(s, q); n = n + 1
				q = q + 4 + (fl % 2 == 1 and 4 or 2)
				if floor(fl / 8) % 2 == 1 then q = q + 2 elseif floor(fl / 64) % 2 == 1 then q = q + 4 elseif floor(fl / 128) % 2 == 1 then q = q + 8 end
			until floor(fl / 32) % 2 == 0
			vx, vy = self:gvarDeltas(g, n + 4, nil, nil, nil)
			if vx then phantom = { vx[n + 1], vx[n + 2] } end
		end
		repeat
			local flags, gi = U16(s, p), U16(s, p + 2); p = p + 4
			comp_i = comp_i + 1
			local dx, dy
			if flags % 2 == 1 then dx, dy = S16(s, p), S16(s, p + 2); p = p + 4
			else
				dx, dy = U8(s, p), U8(s, p + 1); p = p + 2
				if dx >= 128 then dx = dx - 256 end
				if dy >= 128 then dy = dy - 256 end
			end
			if floor(flags / 2) % 2 == 0 then dx, dy = 0, 0 -- point matching: not supported
			elseif vx then dx, dy = dx + vx[comp_i], dy + vy[comp_i] end
			local a, b, c, d = 1, 0, 0, 1
			if floor(flags / 8) % 2 == 1 then a = F2DOT14(s, p); d = a; p = p + 2
			elseif floor(flags / 64) % 2 == 1 then a, d = F2DOT14(s, p), F2DOT14(s, p + 2); p = p + 4
			elseif floor(flags / 128) % 2 == 1 then a, b, c, d = F2DOT14(s, p), F2DOT14(s, p + 2), F2DOT14(s, p + 4), F2DOT14(s, p + 6); p = p + 8 end
			for _, cn in ipairs(self:glyfContours(gi, depth + 1)) do
				local nn = {}
				for i, nd in ipairs(cn) do
					local function tx(x, y) if not x then return nil, nil end return a * x + c * y + dx, b * x + d * y + dy end
					local x, y = tx(nd.x, nd.y)
					local ix, iy = tx(nd.ix, nd.iy)
					local ox, oy = tx(nd.ox, nd.oy)
					nn[i] = { x = x, y = y, ix = ix, iy = iy, ox = ox, oy = oy }
				end
				contours[#contours + 1] = nn
			end
		until floor(flags / 32) % 2 == 0
	end
	return contours, phantom
end

-- ---------- CFF ----------
local function cffIndex(s, o, wide)
	local count = U16(s, o)
	if wide then count = U32(s, o); o = o + 2 end -- CFF2 counts are 32 bit
	if count == 0 then return { count = 0, start = {}, stop = {} }, o + 2 end
	local offSize = U8(s, o + 2)
	local function rd(i)
		local v, p = 0, o + 3 + i * offSize
		for k = 0, offSize - 1 do v = v * 256 + U8(s, p + k) end
		return v
	end
	local base = o + 3 + (count + 1) * offSize - 1
	local idx = { count = count, start = {}, stop = {} }
	for i = 0, count - 1 do idx.start[i] = base + rd(i); idx.stop[i] = base + rd(i + 1) end
	return idx, base + rd(count)
end

local function cffDict(s, o, e)
	local d, ops = {}, {}
	while o < e do
		local b0 = U8(s, o)
		-- 22 and 24 are CFF2's vsindex and vstore. Its blend (23) is skipped: it only varies
		-- hinting values, which aren't used here
		if b0 <= 22 or b0 == 24 then
			local key = b0; o = o + 1
			if b0 == 12 then key = 1200 + U8(s, o); o = o + 1 end
			d[key] = ops; ops = {}
		elseif b0 == 28 then ops[#ops + 1] = S16(s, o + 1); o = o + 3
		elseif b0 == 29 then ops[#ops + 1] = S32(s, o + 1); o = o + 5
		elseif b0 == 30 then
			local str, done = {}, false
			o = o + 1
			while not done and o < e do
				local b = U8(s, o); o = o + 1
				for _, nib in ipairs({ floor(b / 16), b % 16 }) do
					if nib <= 9 then str[#str + 1] = tostring(nib)
					elseif nib == 10 then str[#str + 1] = "."
					elseif nib == 11 then str[#str + 1] = "E"
					elseif nib == 12 then str[#str + 1] = "E-"
					elseif nib == 14 then str[#str + 1] = "-"
					elseif nib == 15 then done = true; break end
				end
			end
			ops[#ops + 1] = tonumber(table.concat(str)) or 0
		elseif b0 >= 32 and b0 <= 246 then ops[#ops + 1] = b0 - 139; o = o + 1
		elseif b0 >= 247 and b0 <= 250 then ops[#ops + 1] = (b0 - 247) * 256 + U8(s, o + 1) + 108; o = o + 2
		elseif b0 >= 251 and b0 <= 254 then ops[#ops + 1] = -(b0 - 251) * 256 - U8(s, o + 1) - 108; o = o + 2
		else o = o + 1 end
	end
	return d
end

local function subrBias(idx)
	if not idx or idx.count < 1240 then return 107 elseif idx.count < 33900 then return 1131 end
	return 32768
end

function Font:initCFF()
	local s, c = self.s, self.t["CFF "].off
	local hdr = U8(s, c + 2)
	local _, p1 = cffIndex(s, c + hdr)         -- Name INDEX
	local top, p2 = cffIndex(s, p1)             -- Top DICT INDEX
	local _, p3 = cffIndex(s, p2)               -- String INDEX
	self.gsubrs = (cffIndex(s, p3))              -- Global Subr INDEX
	local td = cffDict(s, top.start[0], top.stop[0])
	self.charStrings = (cffIndex(s, c + td[17][1]))
	local function privSubrs(dict)
		if not dict[18] then return nil end
		local size, off = dict[18][1], dict[18][2]
		local pd = cffDict(s, c + off, c + off + size)
		if pd[19] then return (cffIndex(s, c + off + pd[19][1])) end
		return nil
	end
	if td[1236] then -- CID font: FDArray + FDSelect
		local fda = (cffIndex(s, c + td[1236][1]))
		self.fdSubrs = {}
		for i = 0, fda.count - 1 do self.fdSubrs[i] = privSubrs(cffDict(s, fda.start[i], fda.stop[i])) end
		self.fdSelect = c + td[1237][1]
	else
		self.lsubrs = privSubrs(td)
	end
end

-- CFF2 (variable .otf): no Name / String INDEX, every font has an FDArray, and the
-- charstrings carry their own deltas (blend) for the regions in the variation store
function Font:initCFF2()
	local s, c = self.s, self.t.CFF2.off
	local p = c + U8(s, c + 2)
	local e = p + U16(s, c + 3)
	local td = cffDict(s, p, e)
	self.gsubrs = (cffIndex(s, e, true))
	self.charStrings = (cffIndex(s, c + td[17][1], true))
	self.vstore = td[24] and c + td[24][1] + 2 -- skips its length field
	self.fdSubrs, self.fdVsIndex, self.blendCache = {}, {}, {}
	local fda = (cffIndex(s, c + td[1236][1], true))
	for i = 0, fda.count - 1 do
		local pv = cffDict(s, fda.start[i], fda.stop[i])[18]
		if pv then
			local o = c + pv[2]
			local pd = cffDict(s, o, o + pv[1])
			if pd[19] then self.fdSubrs[i] = (cffIndex(s, o + pd[19][1], true)) end
			self.fdVsIndex[i] = pd[22] and pd[22][1]
		end
	end
	self.fdSelect = td[1237] and c + td[1237][1] -- left out when there is one font dict
end

-- region scalars that a CFF2 blend uses with this vsindex
function Font:blendScalars(vs)
	local r = self.blendCache[vs]
	if r then return r end
	local s, st = self.s, self.vstore
	local d, rl = st + U32(s, st + 8 + vs * 4), st + U32(s, st + 2)
	r = {}
	for k = 1, U16(s, d + 4) do r[k] = self:regionScalar(rl, U16(s, d + 4 + k * 2)) end
	self.blendCache[vs] = r
	return r
end

function Font:fdOf(g)
	local s, o = self.s, self.fdSelect
	if not o then return 0 end
	local fmt = U8(s, o)
	if fmt == 0 then return U8(s, o + 1 + g) end
	if fmt == 3 then
		local n = U16(s, o + 1)
		for i = 0, n - 1 do
			local r = o + 3 + i * 3
			local first, fd, nxt = U16(s, r), U8(s, r + 2), U16(s, r + 3)
			if g >= first and g < nxt then return fd end
		end
	end
	if fmt == 4 then -- CFF2: as 3 with wider fields
		for i = 0, U32(s, o + 1) - 1 do
			local r = o + 5 + i * 6
			if g >= U32(s, r) and g < U32(s, r + 6) then return U16(s, r + 4) end
		end
	end
	return 0
end

function Font:cffContours(g)
	local s = self.s
	local cs = self.charStrings
	if g >= cs.count then return {} end
	local lsubrs = self.lsubrs
	local fd = self.fdSubrs and self:fdOf(g)
	if fd then lsubrs = self.fdSubrs[fd] end
	local vsindex = self.isCFF2 and self.fdVsIndex[fd] or 0
	local lbias, gbias = subrBias(lsubrs), subrBias(self.gsubrs)
	local stack, nStems, haveWidth = {}, 0, self.isCFF2 -- CFF2 charstrings have no width
	local x, y = 0, 0
	local contours, cur = {}, nil
	local done = false

	local function moveTo(nx, ny)
		closeContour(cur)
		cur = { { x = nx, y = ny } }
		contours[#contours + 1] = cur
		x, y = nx, ny
	end
	local function lineTo(nx, ny)
		cur[#cur + 1] = { x = nx, y = ny }
		x, y = nx, ny
	end
	local function curveTo(c1x, c1y, c2x, c2y, nx, ny)
		local last = cur[#cur]
		last.ox, last.oy = c1x, c1y
		cur[#cur + 1] = { x = nx, y = ny, ix = c2x, iy = c2y }
		x, y = nx, ny
	end
	local function stems()
		if not haveWidth and #stack % 2 == 1 then table.remove(stack, 1) end
		haveWidth = true
		nStems = nStems + floor(#stack / 2)
		stack = {}
	end

	local function run(i, e, depth)
		if depth > 12 then return end
		while i < e and not done do
			local b0 = U8(s, i); i = i + 1
			if b0 >= 32 or b0 == 28 then
				if b0 == 28 then stack[#stack + 1] = S16(s, i); i = i + 2
				elseif b0 <= 246 then stack[#stack + 1] = b0 - 139
				elseif b0 <= 250 then stack[#stack + 1] = (b0 - 247) * 256 + U8(s, i) + 108; i = i + 1
				elseif b0 <= 254 then stack[#stack + 1] = -(b0 - 251) * 256 - U8(s, i) - 108; i = i + 1
				else stack[#stack + 1] = S32(s, i) / 65536; i = i + 4 end
			else
				local op = b0
				if op == 12 then op = 1200 + U8(s, i); i = i + 1 end
				local n = #stack
				if op == 1 or op == 3 or op == 18 or op == 23 then stems()
				elseif op == 19 or op == 20 then
					stems()
					i = i + floor((nStems + 7) / 8)
				elseif op == 21 then
					if not haveWidth and n > 2 then table.remove(stack, 1) end
					haveWidth = true
					moveTo(x + stack[1], y + stack[2]); stack = {}
				elseif op == 22 then
					if not haveWidth and n > 1 then table.remove(stack, 1) end
					haveWidth = true
					moveTo(x + stack[1], y); stack = {}
				elseif op == 4 then
					if not haveWidth and n > 1 then table.remove(stack, 1) end
					haveWidth = true
					moveTo(x, y + stack[1]); stack = {}
				elseif op == 5 then
					for k = 1, n - 1, 2 do lineTo(x + stack[k], y + stack[k + 1]) end
					stack = {}
				elseif op == 6 or op == 7 then
					local horiz = op == 6
					for k = 1, n do
						if horiz then lineTo(x + stack[k], y) else lineTo(x, y + stack[k]) end
						horiz = not horiz
					end
					stack = {}
				elseif op == 8 then
					for k = 1, n - 5, 6 do
						local c1x, c1y = x + stack[k], y + stack[k + 1]
						local c2x, c2y = c1x + stack[k + 2], c1y + stack[k + 3]
						curveTo(c1x, c1y, c2x, c2y, c2x + stack[k + 4], c2y + stack[k + 5])
					end
					stack = {}
				elseif op == 24 then -- rcurveline
					local k = 1
					while k + 5 <= n - 2 do
						local c1x, c1y = x + stack[k], y + stack[k + 1]
						local c2x, c2y = c1x + stack[k + 2], c1y + stack[k + 3]
						curveTo(c1x, c1y, c2x, c2y, c2x + stack[k + 4], c2y + stack[k + 5])
						k = k + 6
					end
					lineTo(x + stack[k], y + stack[k + 1])
					stack = {}
				elseif op == 25 then -- rlinecurve
					local k = 1
					while k + 1 <= n - 6 do lineTo(x + stack[k], y + stack[k + 1]); k = k + 2 end
					local c1x, c1y = x + stack[k], y + stack[k + 1]
					local c2x, c2y = c1x + stack[k + 2], c1y + stack[k + 3]
					curveTo(c1x, c1y, c2x, c2y, c2x + stack[k + 4], c2y + stack[k + 5])
					stack = {}
				elseif op == 26 then -- vvcurveto
					local k, dx1 = 1, 0
					if n % 2 == 1 then dx1 = stack[1]; k = 2 end
					while k + 3 <= n do
						local c1x, c1y = x + dx1, y + stack[k]
						local c2x, c2y = c1x + stack[k + 1], c1y + stack[k + 2]
						curveTo(c1x, c1y, c2x, c2y, c2x, c2y + stack[k + 3])
						dx1 = 0; k = k + 4
					end
					stack = {}
				elseif op == 27 then -- hhcurveto
					local k, dy1 = 1, 0
					if n % 2 == 1 then dy1 = stack[1]; k = 2 end
					while k + 3 <= n do
						local c1x, c1y = x + stack[k], y + dy1
						local c2x, c2y = c1x + stack[k + 1], c1y + stack[k + 2]
						curveTo(c1x, c1y, c2x, c2y, c2x + stack[k + 3], c2y)
						dy1 = 0; k = k + 4
					end
					stack = {}
				elseif op == 30 or op == 31 then -- vhcurveto / hvcurveto
					local k, vert = 1, op == 30
					while k + 3 <= n do
						local extra = (k + 4 == n) and stack[k + 4] or 0
						if vert then
							local c1x, c1y = x, y + stack[k]
							local c2x, c2y = c1x + stack[k + 1], c1y + stack[k + 2]
							curveTo(c1x, c1y, c2x, c2y, c2x + stack[k + 3], c2y + extra)
						else
							local c1x, c1y = x + stack[k], y
							local c2x, c2y = c1x + stack[k + 1], c1y + stack[k + 2]
							curveTo(c1x, c1y, c2x, c2y, c2x + extra, c2y + stack[k + 3])
						end
						k = k + 4; vert = not vert
					end
					stack = {}
				elseif op == 10 or op == 29 then -- callsubr / callgsubr
					local idx = table.remove(stack)
					local set = op == 10 and lsubrs or self.gsubrs
					idx = idx + (op == 10 and lbias or gbias)
					if set and idx >= 0 and idx < set.count then run(set.start[idx], set.stop[idx], depth + 1) end
				elseif op == 15 and self.isCFF2 then -- vsindex
					vsindex = stack[n]; stack = {}
				elseif op == 16 and self.isCFF2 then -- blend: n values, then their deltas per region
					local sc, cnt = self:blendScalars(vsindex), stack[n]
					local k = #sc
					local b = n - 1 - cnt * (k + 1)
					for j = 1, cnt do
						local v, q = stack[b + j], b + cnt + (j - 1) * k
						for m = 1, k do v = v + stack[q + m] * sc[m] end
						stack[b + j] = v
					end
					for j = n, b + cnt + 1, -1 do stack[j] = nil end
				elseif op == 11 then -- return
					return
				elseif op == 14 then -- endchar
					if not haveWidth and (n == 1 or n == 5) then table.remove(stack, 1) end
					haveWidth = true
					closeContour(cur)
					done = true
					return
				elseif op == 1235 then -- flex
					local st = stack
					local c1x, c1y = x + st[1], y + st[2]
					local c2x, c2y = c1x + st[3], c1y + st[4]
					local px, py = c2x + st[5], c2y + st[6]
					curveTo(c1x, c1y, c2x, c2y, px, py)
					local c3x, c3y = px + st[7], py + st[8]
					local c4x, c4y = c3x + st[9], c3y + st[10]
					curveTo(c3x, c3y, c4x, c4y, c4x + st[11], c4y + st[12])
					stack = {}
				elseif op == 1234 then -- hflex
					local st, y0 = stack, y
					local c1x, c1y = x + st[1], y
					local c2x, c2y = c1x + st[2], c1y + st[3]
					local px, py = c2x + st[4], c2y
					curveTo(c1x, c1y, c2x, c2y, px, py)
					local c3x, c3y = px + st[5], py
					local c4x, c4y = c3x + st[6], y0
					curveTo(c3x, c3y, c4x, c4y, c4x + st[7], y0)
					stack = {}
				elseif op == 1236 then -- hflex1
					local st, y0 = stack, y
					local c1x, c1y = x + st[1], y + st[2]
					local c2x, c2y = c1x + st[3], c1y + st[4]
					local px, py = c2x + st[5], c2y
					curveTo(c1x, c1y, c2x, c2y, px, py)
					local c3x, c3y = px + st[6], py
					local c4x, c4y = c3x + st[7], c3y + st[8]
					curveTo(c3x, c3y, c4x, c4y, c4x + st[9], y0)
					stack = {}
				elseif op == 1237 then -- flex1
					local st, x0, y0 = stack, x, y
					local c1x, c1y = x + st[1], y + st[2]
					local c2x, c2y = c1x + st[3], c1y + st[4]
					local px, py = c2x + st[5], c2y + st[6]
					curveTo(c1x, c1y, c2x, c2y, px, py)
					local c3x, c3y = px + st[7], py + st[8]
					local c4x, c4y = c3x + st[9], c3y + st[10]
					local dx, dy = c4x - x0, c4y - y0
					if abs(dx) > abs(dy) then curveTo(c3x, c3y, c4x, c4y, c4x + st[11], y0)
					else curveTo(c3x, c3y, c4x, c4y, x0, c4y + st[11]) end
					stack = {}
				else
					stack = {}
				end
			end
		end
	end
	run(cs.start[g], cs.stop[g], 0)
	closeContour(cur)
	local out = {}
	for _, c in ipairs(contours) do if #c >= 2 then out[#out + 1] = c end end
	return out
end

function Font:contours(g)
	local c = self.glyphCache[g]
	if c then return c end
	local ok, r, phantom = pcall(function()
		if self.isCFF then return self:cffContours(g) end
		if self.t.glyf then return self:glyfContours(g) end
		return {}
	end)
	c = ok and r or {}
	if not ok then print("[Text to Shape] glyph " .. g .. ": " .. tostring(r)) end
	-- TrueType: Text+ places the outline so its left edge sits at the hmtx left side
	-- bearing, even when the glyph's own xMin disagrees (measured on Ninja Naruto)
	if ok and not self.isCFF and self.t.glyf and #c > 0 then
		local o0, o1 = self:locaOffset(g), self:locaOffset(g + 1)
		if o1 > o0 then
			local s = self.s
			local xMin = S16(s, self.t.glyf.off + o0 + 2)
			local hm, nh = self.t.hmtx.off, self.numHMetrics
			local lsb = (g < nh) and S16(s, hm + g * 4 + 2) or S16(s, hm + nh * 4 + (g - nh) * 2)
			local dx = lsb - xMin - (phantom and phantom[1] or 0)
			if dx ~= 0 then
				for _, con in ipairs(c) do
					for _, nd in ipairs(con) do
						nd.x = nd.x + dx
						if nd.ix then nd.ix = nd.ix + dx end
						if nd.ox then nd.ox = nd.ox + dx end
					end
				end
			end
		end
	end
	self.glyphCache[g] = c
	return c
end

-- ---------- kerning ----------
local function coverageIndex(s, o, g)
	local fmt = U16(s, o)
	if fmt == 1 then
		local n = U16(s, o + 2)
		local lo, hi = 0, n - 1
		while lo <= hi do
			local mid = floor((lo + hi) / 2)
			local v = U16(s, o + 4 + mid * 2)
			if v == g then return mid elseif v < g then lo = mid + 1 else hi = mid - 1 end
		end
	elseif fmt == 2 then
		local n = U16(s, o + 2)
		local lo, hi = 0, n - 1
		while lo <= hi do
			local mid = floor((lo + hi) / 2)
			local r = o + 4 + mid * 6
			local st, en = U16(s, r), U16(s, r + 2)
			if g < st then hi = mid - 1 elseif g > en then lo = mid + 1
			else return U16(s, r + 4) + g - st end
		end
	end
	return nil
end

local function classOf(s, o, g)
	local fmt = U16(s, o)
	if fmt == 1 then
		local st, n = U16(s, o + 2), U16(s, o + 4)
		if g >= st and g < st + n then return U16(s, o + 6 + (g - st) * 2) end
	elseif fmt == 2 then
		local n = U16(s, o + 2)
		local lo, hi = 0, n - 1
		while lo <= hi do
			local mid = floor((lo + hi) / 2)
			local r = o + 4 + mid * 6
			local st, en = U16(s, r), U16(s, r + 2)
			if g < st then hi = mid - 1 elseif g > en then lo = mid + 1 else return U16(s, r + 4) end
		end
	end
	return 0
end

local function popcount(v) local c = 0; while v > 0 do c = c + v % 2; v = floor(v / 2) end; return c end

local function xAdvanceOffset(vf)
	if floor(vf / 4) % 2 == 0 then return nil end
	return 2 * popcount(vf % 4)
end

function Font:initKerning()
	local s, t = self.s, self.t
	self.kernCache = {}
	self.pairSubs = nil
	if t.GPOS then
		local g = t.GPOS.off
		local fl, ll = g + U16(s, g + 6), g + U16(s, g + 8)
		local want, any = {}, false
		local nf = U16(s, fl)
		for i = 0, nf - 1 do
			local r = fl + 2 + i * 6
			if TAG(s, r) == "kern" then
				local ft = fl + U16(s, r + 4)
				local nl = U16(s, ft + 2)
				for k = 0, nl - 1 do want[U16(s, ft + 4 + k * 2)] = true; any = true end
			end
		end
		if any then
			local subs = {}
			local nl = U16(s, ll)
			for li = 0, nl - 1 do
				if want[li] then
					local lk = ll + U16(s, ll + 2 + li * 2)
					local ltype, nsub = U16(s, lk), U16(s, lk + 4)
					for si = 0, nsub - 1 do
						local st = lk + U16(s, lk + 6 + si * 2)
						local ty = ltype
						if ty == 9 then ty = U16(s, st + 2); st = st + U32(s, st + 4) end
						if ty == 2 then subs[#subs + 1] = { off = st, lookup = li } end
					end
				end
			end
			if #subs > 0 then self.pairSubs = subs end
		end
	end
	if not self.pairSubs and t.kern then
		local k = t.kern.off
		if U16(s, k) == 0 then
			local pairs_ = {}
			local nt, p = U16(s, k + 2), k + 4
			for _ = 1, nt do
				local len, cov = U16(s, p + 2), U16(s, p + 4)
				if floor(cov / 256) == 0 and cov % 2 == 1 then
					local np = U16(s, p + 6)
					for i = 0, np - 1 do
						local r = p + 14 + i * 6
						local key = U16(s, r) * 65536 + U16(s, r + 2)
						pairs_[key] = (pairs_[key] or 0) + S16(s, r + 4)
					end
				end
				p = p + len
			end
			self.kernPairs = pairs_
		end
	end
end

function Font:kerning(a, b)
	local key = a * 65536 + b
	local c = self.kernCache[key]
	if c then return c end
	local v = 0
	if self.pairSubs then
		local s = self.s
		local doneLookup = {}
		for _, sub_ in ipairs(self.pairSubs) do
			if not doneLookup[sub_.lookup] then
				local o = sub_.off
				local fmt, cov = U16(s, o), o + U16(s, o + 2)
				local vf1, vf2 = U16(s, o + 4), U16(s, o + 6)
				local ci = coverageIndex(s, cov, a)
				if ci then
					local xa = xAdvanceOffset(vf1)
					local sz1, sz2 = popcount(vf1) * 2, popcount(vf2) * 2
					if fmt == 1 then
						local ps = o + U16(s, o + 10 + ci * 2)
						local n = U16(s, ps)
						local rs = 2 + sz1 + sz2
						local lo, hi = 0, n - 1
						while lo <= hi do
							local mid = floor((lo + hi) / 2)
							local r = ps + 2 + mid * rs
							local sg = U16(s, r)
							if sg == b then
								if xa then v = v + S16(s, r + 2 + xa) end
								doneLookup[sub_.lookup] = true
								break
							elseif sg < b then lo = mid + 1 else hi = mid - 1 end
						end
					elseif fmt == 2 then
						local cd1, cd2 = o + U16(s, o + 8), o + U16(s, o + 10)
						local c2n = U16(s, o + 14)
						local c1, c2 = classOf(s, cd1, a), classOf(s, cd2, b)
						local r = o + 16 + (c1 * c2n + c2) * (sz1 + sz2)
						if xa then v = v + S16(s, r + xa) end
						doneLookup[sub_.lookup] = true
					end
				end
			end
		end
	elseif self.kernPairs then
		v = self.kernPairs[key] or 0
	end
	self.kernCache[key] = v
	return v
end

-- ===========================================================================
-- geometry helpers
-- ===========================================================================
local function cubicPoint(p0, p1, p2, p3, t)
	local u = 1 - t
	return u * u * u * p0 + 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t * p3
end

-- polygon approximation of a contour (list of {x, y}), with curves sampled
local function sampleContour(c, steps)
	steps = steps or 8
	local pts = {}
	local n = #c
	for i = 1, n do
		local a, b = c[i], c[i % n + 1]
		pts[#pts + 1] = { a.x, a.y }
		if a.ox or b.ix then
			local ax, ay = a.ox or a.x, a.oy or a.y
			local bx, by = b.ix or b.x, b.iy or b.y
			for k = 1, steps - 1 do
				local t = k / steps
				pts[#pts + 1] = { cubicPoint(a.x, ax, bx, b.x, t), cubicPoint(a.y, ay, by, b.y, t) }
			end
		end
	end
	return pts
end

local function signedArea(pts)
	local A = 0
	for i = 1, #pts do
		local p, q = pts[i], pts[i % #pts + 1]
		A = A + p[1] * q[2] - q[1] * p[2]
	end
	return A / 2
end

local function pointInPoly(x, y, pts)
	local inside, j = false, #pts
	for i = 1, #pts do
		local xi, yi, xj, yj = pts[i][1], pts[i][2], pts[j][1], pts[j][2]
		if (yi > y) ~= (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi) + xi then inside = not inside end
		j = i
	end
	return inside
end

local function bounds(pts, b)
	b = b or { math.huge, math.huge, -math.huge, -math.huge }
	for _, p in ipairs(pts) do
		if p[1] < b[1] then b[1] = p[1] end
		if p[2] < b[2] then b[2] = p[2] end
		if p[1] > b[3] then b[3] = p[1] end
		if p[2] > b[4] then b[4] = p[2] end
	end
	return b
end

-- classify contours of one glyph: additive/subtractive (by winding against the
-- largest contour) and nesting depth (for the order of the booleans)
local function classify(contours)
	local info = {}
	local biggest, bigA = nil, 0
	for i, c in ipairs(contours) do
		local pts = sampleContour(c, 6)
		local A = signedArea(pts)
		info[i] = { pts = pts, area = A }
		if abs(A) > bigA and not c.mark then bigA = abs(A); biggest = i end
	end
	if not biggest then return info end
	local sign = info[biggest].area >= 0 and 1 or -1
	for i, inf in ipairs(info) do
		inf.add = contours[i].mark ~= nil or (inf.area * sign) >= 0
		local depth = 0
		local px, py = inf.pts[1][1], inf.pts[1][2]
		-- a point slightly inside the contour is more robust than a vertex
		local q = inf.pts[floor(#inf.pts / 2) + 1]
		if q then px, py = (px * 0.999 + q[1] * 0.001), (py * 0.999 + q[2] * 0.001) end
		for j, other in ipairs(info) do
			if j ~= i and abs(other.area) > abs(inf.area) and pointInPoly(px, py, other.pts) then depth = depth + 1 end
		end
		inf.depth = depth
	end
	-- owner of a hole: the smallest outline around it. Cutting it only there keeps other
	-- outlines that cross the hole, like the tail of Bahnschrift's Q
	for i, inf in ipairs(info) do
		if not inf.add then
			local bestN, bestA
			for j, other in ipairs(info) do
				if other.add and not contours[j].mark and abs(other.area) > abs(inf.area) then
					local n = 0
					for _, p in ipairs(inf.pts) do if pointInPoly(p[1], p[2], other.pts) then n = n + 1 end end
					if n >= 0.9 * #inf.pts then n = #inf.pts end -- a few points may touch the edge
					local A = abs(other.area)
					if not bestN or n > bestN or (n == bestN and A < bestA) then inf.owner, bestN, bestA = j, n, A end
				end
			end
		end
	end
	return info
end

-- ---------- dashed outlines ----------
-- Text+ line styles (measured): dashes with round ends along each contour from its first
-- point; dash 2, gap 2 and dots of length 0, in units of the outline width (the round
-- ends add half a width on both sides)
local DASHES = { { 2, 2 }, { 0, 2 }, { 2, 2, 0, 2 }, { 2, 2, 0, 2, 0, 2 } }

-- a contour as a chain of short pieces with exact tangents: { x, y, tx, ty (leaving), ax, ay
-- (arriving at the next), len, straight }
local function strokePieces(c, few)
	local out, n = {}, #c
	for i = 1, n do
		local a, b = c[i], c[i % n + 1]
		if a.ox or b.ix then
			local x1, y1, x2, y2 = a.ox or a.x, a.oy or a.y, b.ix or b.x, b.iy or b.y
			local function at(t)
				local u = 1 - t
				local x, y = cubicPoint(a.x, x1, x2, b.x, t), cubicPoint(a.y, y1, y2, b.y, t)
				local dx = u * u * (x1 - a.x) + 2 * u * t * (x2 - x1) + t * t * (b.x - x2)
				local dy = u * u * (y1 - a.y) + 2 * u * t * (y2 - y1) + t * t * (b.y - y2)
				return x, y, dx, dy
			end
			local steps = 12
			if few then
				-- a piece per 18 degrees of turning keeps the shape light
				local turn, lx, ly = 0, nil, nil
				for _, v in ipairs({ { x1 - a.x, y1 - a.y }, { x2 - x1, y2 - y1 }, { b.x - x2, b.y - y2 } }) do
					if v[1] * v[1] + v[2] * v[2] > 1e-16 then
						if lx then turn = turn + math.abs(math.atan2(lx * v[2] - ly * v[1], lx * v[1] + ly * v[2])) end
						lx, ly = v[1], v[2]
					end
				end
				steps = math.max(2, math.min(12, math.ceil(turn / 0.315)))
			end
			local px, py, pdx, pdy = at(0)
			for k = 1, steps do
				local x, y, dx, dy = at(k / steps)
				local cx, cy = x - px, y - py
				local l = math.sqrt(cx * cx + cy * cy)
				if l > 1e-9 then
					local l0, l1 = math.sqrt(pdx * pdx + pdy * pdy), math.sqrt(dx * dx + dy * dy)
					local tx, ty = cx / l, cy / l
					local p = { x = px, y = py, ex = x, ey = y, len = l, tx = tx, ty = ty, ax = tx, ay = ty }
					if l0 > 1e-9 then p.tx, p.ty = pdx / l0, pdy / l0 end
					if l1 > 1e-9 then p.ax, p.ay = dx / l1, dy / l1 end
					out[#out + 1] = p
					px, py = x, y
				end
				pdx, pdy = dx, dy
			end
		else
			local dx, dy = b.x - a.x, b.y - a.y
			local l = math.sqrt(dx * dx + dy * dy)
			if l > 1e-9 then
				out[#out + 1] = { x = a.x, y = a.y, ex = b.x, ey = b.y, len = l, tx = dx / l, ty = dy / l, ax = dx / l, ay = dy / l, straight = true }
			end
		end
	end
	return out
end

-- part of a piece between fractions u and v (tangents turned in proportion)
local function subPiece(p, u, v)
	u, v = math.max(u, 0), math.min(v, 1); if u == 0 and v == 1 then return p end
	local function lerp(a, b, t) return a + (b - a) * t end
	local function tan(t)
		local x, y = lerp(p.tx, p.ax, t), lerp(p.ty, p.ay, t)
		local l = math.sqrt(x * x + y * y)
		if l < 1e-9 then return p.tx, p.ty end
		return x / l, y / l
	end
	-- points on the Hermite curve of the piece
	local function at(t)
		if p.straight then return lerp(p.x, p.ex, t), lerp(p.y, p.ey, t) end
		local h = p.len / 3
		return cubicPoint(p.x, p.x + p.tx * h, p.ex - p.ax * h, p.ex, t), cubicPoint(p.y, p.y + p.ty * h, p.ey - p.ay * h, p.ey, t)
	end
	local x0, y0 = at(u)
	local x1, y1 = at(v)
	local q = { x = x0, y = y0, ex = x1, ey = y1, straight = p.straight, len = math.sqrt((x1 - x0) ^ 2 + (y1 - y0) ^ 2) }
	q.tx, q.ty = tan(u); q.ax, q.ay = tan(v)
	return q
end

-- the edge at distance r on the right-hand side of a chain of pieces, added to the points in L;
-- closed: the chain runs around a whole contour, and the edge ends where it started
local function strokeEdge(L, ps, r, join, miterLimit, closed)
	local function pt(x, y) L[#L + 1] = { x = x, y = y } end
	local function corner(prev, p, sx, sy)
		local cross = prev.ax * p.ty - prev.ay * p.tx
		local dot = prev.ax * p.tx + prev.ay * p.ty
		if math.abs(cross) > 1e-3 or dot < 0 then
			if cross < 0 then pt(p.x, p.y); pt(sx, sy) -- inner side: through the corner itself
			else
				local last = L[#L]
				if join == 0 or join == 3 then -- miter
					local ratio = math.sqrt(2 / math.max(1e-9, 1 + dot))
					if ratio <= (miterLimit or 10) then
						local mx, my = prev.ay + p.ty, -(prev.ax + p.tx)
						local ml = math.sqrt(mx * mx + my * my)
						if ml > 1e-9 then pt(p.x + mx / ml * r * ratio, p.y + my / ml * r * ratio) end
					end
				elseif join == 1 then -- round, a quarter turn at most per arc
					local ang = math.atan2(cross, dot)
					if ang < 0 then ang = math.pi end
					local parts = math.ceil(ang / (math.pi / 2) - 1e-6)
					local da = ang / parts
					local h = 4 / 3 * math.tan(da / 4) * r
					local dx, dy = prev.ax, prev.ay
					for _ = 1, parts do
						last = L[#L]
						last.ox, last.oy = last.x + dx * h, last.y + dy * h
						local c, s = math.cos(da), math.sin(da)
						dx, dy = dx * c - dy * s, dx * s + dy * c
						local x, y = p.x + dy * r, p.y - dx * r
						L[#L + 1] = { x = x, y = y, ix = x - dx * h, iy = y - dy * h }
					end
					last = nil
				end
				if last then pt(sx, sy) end
			end
		end
	end
	-- where the curve is tighter than the outline, the inner edge would run backwards and leave holes:
	-- there every piece counts as a straight bar
	local function flat(p)
		if p.straight or p.len <= 0 then return p end
		local cx, cy = p.ex - p.x, p.ey - p.y
		local ox, oy = cx + (p.ay - p.ty) * r, cy - (p.ax - p.tx) * r
		if ox * cx + oy * cy > 0.05 * (cx * cx + cy * cy) then return p end
		local l = math.sqrt(cx * cx + cy * cy)
		return { x = p.x, y = p.y, ex = p.ex, ey = p.ey, tx = cx / l, ty = cy / l, ax = cx / l, ay = cy / l, len = p.len, straight = true }
	end
	local list = {}
	for i, p in ipairs(ps) do list[i] = flat(p) end
	for i, p in ipairs(list) do
		local sx, sy = p.x + p.ty * r, p.y - p.tx * r
		local ex, ey = p.ex + p.ay * r, p.ey - p.ax * r
		if i == 1 then pt(sx, sy) else corner(list[i - 1], p, sx, sy) end
		if p.len > 0 then
			if p.straight then pt(ex, ey)
			else
				local last = L[#L]
				local h = math.sqrt((ex - sx) ^ 2 + (ey - sy) ^ 2) / 3
				last.ox, last.oy = last.x + p.tx * h, last.y + p.ty * h
				L[#L + 1] = { x = ex, y = ey, ix = ex - p.ax * h, iy = ey - p.ay * h }
			end
		end
	end
	if closed then
		local p = list[1]
		corner(list[#list], p, p.x + p.ty * r, p.y - p.tx * r)
	end
end

-- one closed shape holding the whole outline of all the contours (solid: both edges of every
-- contour; dashed: every dash traced around). Hairline bridges (there and back, so without area)
-- lead from one part to the next
local function strokeShape(contours, width, style, join, miterLimit)
	local r, pat = width / 2, DASHES[style]
	local K = 0.5522847498 * r
	local loops = {}
	local function reversed(ps)
		local back = {}
		for i = #ps, 1, -1 do
			local p = ps[i]
			back[#back + 1] = { x = p.ex, y = p.ey, ex = p.x, ey = p.y, tx = -p.ax, ty = -p.ay, ax = -p.tx, ay = -p.ty, len = p.len, straight = p.straight }
		end
		return back
	end
	for _, c in ipairs(contours) do
		local pieces, total = strokePieces(c, not pat), 0
		for _, p in ipairs(pieces) do p.s = total; total = total + p.len end
		if not pat and #pieces > 0 then
			for _, ps in ipairs({ pieces, reversed(pieces) }) do
				local L = {}
				strokeEdge(L, ps, r, join, miterLimit, true)
				loops[#loops + 1] = L
			end
		end
		local s, k = 0, 1
		while pat and #pieces > 0 and s < total - 1e-7 do
			local s1 = math.min(total, s + pat[k] * width)
			local chain = {}
			for _, p in ipairs(pieces) do
				if p.s + p.len > s + 1e-9 and p.s < s1 - 1e-9 then
					chain[#chain + 1] = subPiece(p, (s - p.s) / p.len, (s1 - p.s) / p.len)
				elseif s1 - s < 1e-9 and #chain == 0 and p.s + p.len > s then
					local q = subPiece(p, (s - p.s) / p.len, math.min(1, (s - p.s) / p.len + 1e-6))
					chain[1] = { x = q.x, y = q.y, ex = q.x, ey = q.y, tx = q.tx, ty = q.ty, ax = q.tx, ay = q.ty, len = 0, straight = true }
				end
			end
			if #chain > 0 then
				local L = {}
				-- quarter circles around (x, y) from direction (dx, dy), turning left by two quarters
				local function arc(x, y, dx, dy, quarters)
					for _ = 1, quarters do
						local ex, ey = -dy, dx
						local last = L[#L]
						last.ox, last.oy = last.x + ex * K, last.y + ey * K
						L[#L + 1] = { x = x + ex * r, y = y + ey * r, ix = x + ex * r + dx * K, iy = y + ey * r + dy * K }
						dx, dy = ex, ey
					end
				end
				local z, a = chain[#chain], chain[1]
				strokeEdge(L, chain, r, join, miterLimit)
				arc(z.ex, z.ey, z.ay, -z.ax, 2)
				local first = #L + 1
				strokeEdge(L, reversed(chain), r, join, miterLimit)
				-- the back edge starts where the round end stopped: drop the doubled point
				L[first - 1].ox, L[first - 1].oy = L[first].ox, L[first].oy
				table.remove(L, first)
				arc(a.x, a.y, -a.ty, a.tx, 2)
				loops[#loops + 1] = L
			end
			s = s1 + pat[k + 1] * width
			k = (k + 2 > #pat) and 1 or k + 2
		end
	end
	if #loops == 0 then return nil end
	local shape = {}
	for _, L in ipairs(loops) do for _, nd in ipairs(L) do shape[#shape + 1] = nd end end
	for i = #loops - 1, 2, -1 do shape[#shape + 1] = { x = loops[i][1].x, y = loops[i][1].y } end
	return shape
end

-- ===========================================================================
-- Text+ reading
-- ===========================================================================
local function inp(tool, id, t)
	local ok, v = pcall(function() return tool:GetInput(id, t) end)
	if ok then return v end
	return nil
end

local function num(v, d) if type(v) == "number" then return v end return d end
local function pt(v, dx, dy)
	if type(v) == "table" then return v[1] or v.X or dx, v[2] or v.Y or dy end
	return dx, dy
end

-- An element that was never switched on in the Inspector has no inputs yet; when
-- Character Level Styling turns it on, Text+ draws it as a plain white Text Fill
-- (its preset name, e.g. "Red Outline", is not applied; measured).
-- An element that is switched on but whose inputs Fusion hasn't created yet is drawn
-- with its preset (values read from a fresh Text+).
local ELEMENT_PRESETS = {
	[2] = { shape = 1, r = 1, g = 0, b = 0, a = 1, thickness = 0.02, offX = 0, offY = 0 },                      -- Red Outline
	[3] = { shape = 0, r = 0, g = 0, b = 0, a = 1, thickness = 0.02, offX = 0.05, offY = -0.05, soft = 5 },     -- Black Shadow
	[4] = { shape = 2, r = 0, g = 0, b = 1, a = 1, thickness = 0.02, offX = 0, offY = 0 },                      -- Blue Border
}
local ELEMENT_PLAIN = { shape = 0, r = 1, g = 1, b = 1, a = 1, thickness = 0.02, offX = 0, offY = 0 }

local function readElements(tool, t)
	local els = {}
	for i = 1, 8 do
		local on = num(inp(tool, "Enabled" .. i, t), i == 1 and 1 or 0) == 1
		local def = on and ELEMENT_PRESETS[i] or ELEMENT_PLAIN
		local e = {
			index = i,
			enabled = on,
			shape = num(inp(tool, "ElementShape" .. i, t), def.shape),   -- 0 Text Fill, 1 Text Outline, 2 Border Fill, 3 Border Outline
			fillType = num(inp(tool, "Type" .. i, t), 0),                -- 0 Solid, 1 Image, 2 Gradient
			r = num(inp(tool, "Red" .. i, t), def.r), g = num(inp(tool, "Green" .. i, t), def.g),
			b = num(inp(tool, "Blue" .. i, t), def.b), a = num(inp(tool, "Alpha" .. i, t), def.a),
			opacity = num(inp(tool, "Opacity" .. i, t), 1),
			thickness = num(inp(tool, "Thickness" .. i, t), def.thickness),
			-- without a corner setting: round when the element is on in the Inspector, sharp when only
			-- letter styling switches it on (measured)
			join = num(inp(tool, "JoinStyle" .. i, t), on and 1 or 0),
			priority = num(inp(tool, "PriorityBack" .. i, t), 9 - i),
			level = num(inp(tool, "Level" .. i, t), 3),            -- borders: 0 text, 1 line, 2 word, 3 character
			extH = num(inp(tool, "ExtendHorizontal" .. i, t), 0),
			extV = num(inp(tool, "ExtendVertical" .. i, t), 0),
			round = num(inp(tool, "Round" .. i, t), 0),
			softness = num(inp(tool, "Softness" .. i, t), 1) ~= 0
				and (num(inp(tool, "SoftnessX" .. i, t), def.soft or 0) + num(inp(tool, "SoftnessY" .. i, t), 0)) or 0,
			miterLimit = num(inp(tool, "MiterLimit" .. i, t), 10),
			outsideOnly = num(inp(tool, "OutsideOnly" .. i, t), 0),
			adapt = num(inp(tool, "AdaptThicknessToPerspective" .. i, t), 0),
			lineStyle = num(inp(tool, "LineStyle" .. i, t), 0),    -- 0 solid, 1.. dashes and dots
			szX = num(inp(tool, "SizeX" .. i, t), 1), szY = num(inp(tool, "SizeY" .. i, t), 1),
			shX = num(inp(tool, "ShearX" .. i, t), 0), shY = num(inp(tool, "ShearY" .. i, t), 0),
			angZ = num(inp(tool, "AngleZ" .. i, t), 0),
			angX = num(inp(tool, "AngleX" .. i, t), 0), angY = num(inp(tool, "AngleY" .. i, t), 0),
			offZ = num(inp(tool, "OffsetZ" .. i, t), 0), pivZ = num(inp(tool, "PivotZ" .. i, t), 0),
		}
		e.pivX, e.pivY = pt(inp(tool, "Pivot" .. i, t), 0, 0)
		local off = inp(tool, "Offset" .. i, t)
		if off == nil then e.offX, e.offY = def.offX, def.offY else e.offX, e.offY = pt(off, 0, 0) end
		els[i] = e
	end
	return els
end

-- Character Level Styling: returns list of { id, s, e, v, str, idx } (s/e are 0-based character indexes)
local function readCLS(mod)
	local out = {}
	local st = mod:SaveSettings()
	local mt = st and st.Tools and st.Tools[mod.Name]
	local cls = mt and mt.Inputs and mt.Inputs.CharacterLevelStyling
	if not cls then return out end
	if cls.SourceOp then print("[Text to Shape] Character Level Styling is animated; only its saved value is used") end
	local arr = cls.Value and cls.Value.Array
	if type(arr) ~= "table" then return out end
	for _, a in ipairs(arr) do
		if type(a) == "table" and a[1] then
			out[#out + 1] = { id = a[1], s = a[2] or 0, e = a[3] or a[2] or 0, v = a.Value, str = a.String, idx = a.Index or 0 }
		end
	end
	return out
end

-- Follower modifier: every character gets the follower's values at its own delayed time.
-- Its timing is all in this one table.
local FOLLOW = {
	-- stored Order value -> rule (measured; 7 = Automatic, 4 and 5 random, 6 Manual Curve)
	order = { [0] = "leftRight", "rightLeft", "insideOut", "outsideIn", "oneByOne", "random", "manual", "leftRight" },
	-- which character starts when: i = 0 .. n-1 in the text (spaces count, says the manual), result = place in line
	rank = {
		leftRight = function(i, n) return i end,
		rightLeft = function(i, n) return n - 1 - i end,
		insideOut = function(i, n) return floor(abs(i - (n - 1) / 2)) end, -- the middle one or two first
		outsideIn = function(i, n) return math.min(i, n - 1 - i) end,      -- both ends first
	},
	-- frames between two places; last = characters - 1. DelayType 0 None, 1 Between Each
	-- Character, 2 Between First and Last Character (measured)
	step = {
		[0] = function(delay, last) return 0 end,
		function(delay, last) return delay end,
		function(delay, last) return last > 0 and delay / last or 0 end,
	},
	orderDefault = 7, delayTypeDefault = 1, delayDefault = 0,
	countBreaks = true,      -- line breaks take a place too, as in Write On (guess)
	firstIndex = 0,          -- First / Last Character count from 0
	rangeOwnOrder = true,    -- with a Character Range the places are counted inside the range
	static = false,          -- the manual: values that aren't animated in the follower do nothing
	-- input -> styling id ({ x, y } for points)
	ids = { Size = 102, Underline = 105, Strikeout = 106, CharacterSpacing = 1300, WordSpacing = 1200, LineSpacing = 1100 },
	whole = { [105] = true, [106] = true, [2000] = true, [2010] = true, [2201] = true, [2202] = true, [2203] = true, [2300] = true },
}
for p, b in pairs({ Character = 1300, Word = 1200, Line = 1100 }) do
	for k, s in pairs({ PivotZ = 12, AngleX = 20, AngleY = 21, AngleZ = 22, ShearX = 30, ShearY = 31, SizeX = 40, SizeY = 41, OffsetZ = 52 }) do
		FOLLOW.ids[p .. k] = b + s
	end
	FOLLOW.ids[p .. "Pivot"], FOLLOW.ids[p .. "Offset"] = { b + 10, b + 11 }, { b + 50, b + 51 }
end
for i = 1, 8 do
	for k, id in pairs({ Enabled = 2000, ElementShape = 2010, Thickness = 2200, OutsideOnly = 2201, JoinStyle = 2202, LineStyle = 2203,
		MiterLimit = 2204, Level = 2300, ExtendHorizontal = 2301, ExtendVertical = 2302, Round = 2303, Red = 2401, Green = 2402,
		Blue = 2403, Alpha = 2404, Opacity = 2600, Offset = { 2710, 2711 }, OffsetZ = 2712, Pivot = { 2720, 2721 }, PivotZ = 2722,
		AngleX = 2730, AngleY = 2731, AngleZ = 2732, ShearX = 2740, ShearY = 2741, SizeX = 2750, SizeY = 2751 }) do
		FOLLOW.ids[k .. i] = type(id) == "table" and { id[1], id[2], idx = i - 1 } or { id, idx = i - 1 }
	end
end

-- the follower's animated values as styling entries; cps = the text's code points
local function readFollower(mod, t, cps)
	local out = {}
	local ok, st = pcall(function() return mod:SaveSettings() end)
	local mt = ok and type(st) == "table" and type(st.Tools) == "table" and st.Tools[mod.Name]
	local ins = type(mt) == "table" and mt.Inputs or {}
	local use, left = {}, {}
	for name, v in pairs(ins) do
		if type(v) == "table" then
			local driven = v.SourceOp ~= nil or v.Expression ~= nil
			if FOLLOW.ids[name] then
				if driven or FOLLOW.static then use[#use + 1] = name end
			elseif driven and not ({ Text = 1, Order = 1, Delay = 1, DelayType = 1, DelayByCharacterPosition = 1, Range = 1, FirstCharacter = 1, LastCharacter = 1 })[name] then
				left[#left + 1] = name
			end
		end
	end
	table.sort(use); table.sort(left)
	if #left > 0 then print("[Text to Shape] Follower: not converted: " .. table.concat(left, ", ")) end
	if #use == 0 then return out end

	-- the characters that take part, in text order
	local a, b = 0, #cps - 1
	local ranged = num(inp(mod, "Range", t), 0) == 1
	if ranged then
		a = num(inp(mod, "FirstCharacter", t), 0) - FOLLOW.firstIndex
		b = num(inp(mod, "LastCharacter", t), 20) - FOLLOW.firstIndex
	end
	local chars, n = {}, 0
	for i = 0, #cps - 1 do
		if FOLLOW.countBreaks or cps[i + 1] ~= 10 then
			local inside = i >= a and i <= b
			if inside or not FOLLOW.rangeOwnOrder then
				if inside then chars[#chars + 1] = { i = i, at = n } end
				n = n + 1
			end
		end
	end

	local order = FOLLOW.order[num(inp(mod, "Order", t), FOLLOW.orderDefault)]
	local rank = FOLLOW.rank[order]
	-- the random orders come from a fixed sequence inside Fusion that can't be read; measuring it
	-- on a temporary Text+ is left out for now, because that test froze Resolve (2026-12-21)
	if order == "oneByOne" or order == "random" then print("[Text to Shape] Follower: random orders aren't converted yet; using left to right") end
	rank = rank or FOLLOW.rank.leftRight
	local last = n - 1
	local step = (FOLLOW.step[num(inp(mod, "DelayType", t), FOLLOW.delayTypeDefault)] or FOLLOW.step[1])(num(inp(mod, "Delay", t), FOLLOW.delayDefault), last)

	for _, name in ipairs(use) do
		local id, seen = FOLLOW.ids[name], {}
		if type(id) ~= "table" then id = { id } end
		for _, c in ipairs(chars) do
			local ct = t - rank(c.at, n) * step
			-- Manual Curve: "Delay by Character Position" read at the letter's position, in frames (measured)
			if order == "manual" then ct = t - num(inp(mod, "DelayByCharacterPosition", c.at), 0) end
			if seen[ct] == nil then seen[ct] = inp(mod, name, ct) or false end
			local v = seen[ct]
			local function put(k, x)
				if type(x) ~= "number" then return end
				if FOLLOW.whole[id[k]] then x = floor(x + 0.5) end
				out[#out + 1] = { id = id[k], s = c.i, e = c.i, v = x, idx = id.idx or 0 }
			end
			if id[2] then
				if type(v) == "table" then local x, y = pt(v, 0, 0); put(1, x); put(2, y) end
			else put(1, v) end
		end
	end
	return out
end

-- walks the modifiers on Styled Text (Text+ <- Follower <- Character Level Styling ...). The one
-- nearest the Text+ is applied last, so it wins (guess for a follower on top of styling)
local function readStyling(tool, t, text)
	local mods, input = {}, tool.StyledText
	for _ = 1, 16 do
		local ok, mod = pcall(function() return input:GetConnectedOutput():GetTool() end)
		local id = ok and mod and mod:GetAttrs().TOOLS_RegID
		if id ~= "StyledTextCLS" and id ~= "StyledTextFollower" then
			if type(id) == "string" then print("[Text to Shape] Styled Text is driven by " .. tostring(mod.Name) .. " (" .. id .. "); its text is used, its styling isn't converted") end
			break
		end
		table.insert(mods, 1, { mod = mod, id = id })
		input = mod.Text
	end
	local out, cps = {}, codepoints((text:gsub("\r\n", "\n"):gsub("\r", "\n")))
	for _, m in ipairs(mods) do
		local list = m.id == "StyledTextCLS" and readCLS(m.mod) or readFollower(m.mod, t, cps)
		for _, a in ipairs(list) do out[#out + 1] = a end
	end
	return out
end

-- Manual Kerning / Manual Positioning: same entries and ids as Character Level Styling (measured)
local function readManual(tool)
	local out = {}
	local ok, st = pcall(function() return tool:SaveSettings() end)
	local ins = ok and st and st.Tools and st.Tools[tool.Name] and st.Tools[tool.Name].Inputs or {}
	for _, id in ipairs({ "ManualFontKerningPlacement", "ManualFontKerning", "ManualFontPlacement" }) do
		local v = ins[id]
		if v and v.SourceOp then print("[Text to Shape] " .. id .. " is animated and isn't converted") end
		for _, a in ipairs(v and type(v.Value) == "table" and v.Value.Array or {}) do
			if type(a) == "table" and a[1] then
				out[#out + 1] = { id = a[1], s = a[2] or 0, e = a[3] or a[2] or 0, v = a.Value, str = a.String, idx = a.Index or 0 }
			end
		end
	end
	return out
end

-- the Path layout's line at the current frame: { closed =, points }
local function readPath(tool, t)
	local v = inp(tool, "Path", t)
	local pts = type(v) == "table" and v.Points
	if not pts then
		local ok, st = pcall(function() return tool:SaveSettings() end)
		local p = ok and st and st.Tools and st.Tools[tool.Name] and st.Tools[tool.Name].Inputs.Path
		v = p and p.Value
		pts = type(v) == "table" and v.Points
	end
	if not pts or not pts[1] or not pts[2] then return nil end
	return { closed = v.Closed == true or v.Closed == 1, points = pts }
end

local function readTextPlus(tool, t)
	local d = {}
	d.name = tool.Name
	d.isShape = tool:GetAttrs().TOOLS_RegID == "sText"
	d.text = inp(tool, "StyledText", t) or ""
	d.font = inp(tool, "Font", t) or "Arial"
	d.style = inp(tool, "Style", t) or "Regular"
	d.size = num(inp(tool, "Size", t), 0.08)
	d.cs = num(inp(tool, "CharacterSpacing", t), 1)
	d.ls = num(inp(tool, "LineSpacing", t), 1)
	d.hAnchor = num(inp(tool, "HorizontalLeftCenterRight", t), 0)
	d.vAnchor = num(inp(tool, "VerticalTopCenterBottom", t), 0)
	d.baseFirst = num(inp(tool, "CenterOnBaseOfFirstLine", t), 0)
	d.angleZ = num(inp(tool, "AngleZ", t), 0)
	d.kerning = num(inp(tool, "UseFontKerning", t), 1)
	d.cx, d.cy = pt(inp(tool, "Center", t), 0.5, 0.5)
	if d.isShape then
		-- shapes have no frame: square width units around 0, 0
		d.cx, d.cy = pt(inp(tool, "Center", t), 0, 0)
		d.cx, d.cy = d.cx + 0.5, d.cy + 0.5
		d.w, d.h = 1, 1
		if num(inp(tool, "WritePosition", t), 0) ~= 0 or num(inp(tool, "WriteLength", t), 1) ~= 1 then
			print("[Text to Shape] Outline Position / Length isn't converted")
		end
	elseif num(inp(tool, "UseFrameFormatSettings", t), 1) == 1 then
		d.w = tonumber(comp:GetPrefs("Comp.FrameFormat.Width")) or 1920
		d.h = tonumber(comp:GetPrefs("Comp.FrameFormat.Height")) or 1080
	else
		d.w = num(inp(tool, "Width", t), 1920)
		d.h = num(inp(tool, "Height", t), 1080)
	end
	d.layoutType = num(inp(tool, "LayoutType", t), 0)
	-- Transform tab: Characters / Words / Lines, applied to every character / word / line
	local function readTf(p)
		local ox, oy = pt(inp(tool, p .. "Offset", t), 0, 0)
		local pvx, pvy = pt(inp(tool, p .. "Pivot", t), 0, 0)
		return {
			offX = ox, offY = oy, pivX = pvx, pivY = pvy,
			angZ = num(inp(tool, p .. "AngleZ", t), 0),
			angX = num(inp(tool, p .. "AngleX", t), 0), angY = num(inp(tool, p .. "AngleY", t), 0),
			offZ = num(inp(tool, p .. "OffsetZ", t), 0), pivZ = num(inp(tool, p .. "PivotZ", t), 0),
			order = num(inp(tool, p .. "RotationOrder", t), 0),
			shX = num(inp(tool, p .. "ShearX", t), 0), shY = num(inp(tool, p .. "ShearY", t), 0),
			szX = num(inp(tool, p .. "SizeX", t), 1), szY = num(inp(tool, p .. "SizeY", t), 1),
		}
	end
	d.charTf = readTf("Character")
	d.wordTf = readTf("Word")
	d.lineTf = readTf("Line")
	d.ws = num(inp(tool, "WordSpacing", t), 1)
	d.tabs = {}
	for i = 1, 8 do
		d.tabs[i] = { pos = num(inp(tool, "Tab" .. i .. "Position", t), i / 8), align = num(inp(tool, "Tab" .. i .. "Alignment", t), 0) }
	end
	d.layoutSize = num(inp(tool, "LayoutSize", t), 1)
	d.layoutPivX, d.layoutPivY = pt(inp(tool, "Pivot", t), 0.5, 0.5)
	d.woStart, d.woEnd = num(inp(tool, "Start", t), 0), num(inp(tool, "End", t), 1)
	d.angleX, d.angleY = num(inp(tool, "AngleX", t), 0), num(inp(tool, "AngleY", t), 0)
	d.rotOrder, d.layoutPivZ = num(inp(tool, "RotationOrder", t), 0), num(inp(tool, "PivotZ", t), 0)
	d.centerZ, d.perspective = num(inp(tool, "CenterZ", t), 0), num(inp(tool, "Perspective", t), 1)
	d.underline, d.strikeout = num(inp(tool, "Underline", t), 0) ~= 0, num(inp(tool, "Strikeout", t), 0) ~= 0
	d.mono = num(inp(tool, "ForceMonospaced", t), 0)
	-- Text Box layout
	d.wrap, d.clip = num(inp(tool, "Wrap", t), 1) ~= 0, num(inp(tool, "Clip", t), 0) ~= 0
	d.justH, d.justV = num(inp(tool, "HorizontallyJustified", t), 0), num(inp(tool, "VerticallyJustified", t), 0)
	d.pathW, d.pathH = num(inp(tool, "LayoutWidth", t), 0.5), num(inp(tool, "LayoutHeight", t), 0.5)
	d.pathPos = num(inp(tool, "PositionOnPath", t), 0.5)
	if d.layoutType == 3 then d.path = readPath(tool, t) end
	d.elements = readElements(tool, t)
	if d.isShape then for _, e in ipairs(d.elements) do e.softness = 0 end end -- sText has none
	d.cls = readStyling(tool, t, d.text)
	for _, a in ipairs(readManual(tool)) do d.cls[#d.cls + 1] = a end
	return d
end

-- CLS ids (from Text+ / the TextJitter fuse): text 100 font, 109 style, 102 size; character
-- transform 1300 + 0 spacing, 10/11 pivot, 20/21/22 angle, 30/31 shear, 40/41 size, 50/51 offset;
-- shading (Index = element - 1) 2000 enabled, 2010 appearance, 2200 thickness, 2202 join,
-- 2401-2404 RGBA, 2600 opacity, 2710/2711 offset.
-- transform suffixes; base 1300 characters, 1200 words, 1100 lines
local TF_SFX = { [0] = "cs", [10] = "pivX", [11] = "pivY", [12] = "pivZ", [20] = "angX", [21] = "angY", [22] = "angZ", [30] = "shX", [31] = "shY",
	[40] = "szX", [41] = "szY", [50] = "offX", [51] = "offY", [52] = "offZ" }
local TF_BASE = { [1300] = "tf", [1200] = "wtf", [1100] = "ltf" }
local EL_KEY = { [2000] = "enabled", [2010] = "shape", [2200] = "thickness", [2201] = "outsideOnly", [2202] = "join", [2203] = "lineStyle", [2401] = "r", [2402] = "g",
	[2403] = "b", [2404] = "a", [2600] = "opacity", [2710] = "offX", [2711] = "offY", [2712] = "offZ",
	[2720] = "pivX", [2721] = "pivY", [2722] = "pivZ", [2730] = "angX", [2731] = "angY", [2732] = "angZ", [2740] = "shX", [2741] = "shY", [2750] = "szX", [2751] = "szY",
[2300] = "level", [2301] = "extH", [2302] = "extV", [2303] = "round" }

EL_KEY[2204] = "miterLimit"

-- resolves the style of every character (index 0-based over the whole text)
local function charStyles(d, nChars)
	local styles = {}
	for i = 0, nChars - 1 do
		local function copy(src) local o = {} for k, v in pairs(src) do o[k] = v end return o end
		styles[i] = { underline = d.underline, strikeout = d.strikeout, font = d.font, style = d.style, size = d.size, cs = d.cs, ws = d.ws,
			tf = copy(d.charTf), wtf = copy(d.wordTf), ltf = copy(d.lineTf), el = {} }
	end
	local unknown = {}
	for _, c in ipairs(d.cls) do
		for i = math.max(0, c.s), math.min(nChars - 1, c.e) do
			local st = styles[i]
			local id = c.id
			local tbase = TF_BASE[id - (id % 100)]
			local tkey = tbase and TF_SFX[id % 100]
			if id == 100 and c.str then st.font = c.str
			elseif id == 109 and c.str then st.style = c.str
			elseif id == 102 then st.size = c.v or 0
			elseif id == 105 then st.underline = (c.v or 0) ~= 0
			elseif id == 106 then st.strikeout = (c.v or 0) ~= 0
			elseif tkey then
				if tkey == "cs" then
					if tbase == "tf" then st.cs = c.v or 0 elseif tbase == "wtf" then st.ws = c.v or 0 else unknown[id] = true end
				else
					st[tbase][tkey] = c.v or 0
				end
			elseif EL_KEY[id] then
				local k = (c.idx or 0) + 1
				st.el[k] = st.el[k] or {}
				local key = EL_KEY[id]
				local v = c.v or 0
				if key == "enabled" then v = (v == 1) end
				st.el[k][key] = v
			elseif id ~= 1002 then -- 1002: written by Text+ without a value, meaning unknown
				unknown[id] = true
			end
		end
	end
	local list = {}
	for id in pairs(unknown) do list[#list + 1] = tostring(id) end
	if #list > 0 then
		table.sort(list)
		print("[Text to Shape] Character Level Styling ids not converted yet: " .. table.concat(list, ", "))
	end
	return styles
end

-- ===========================================================================
-- layout
-- ===========================================================================
local function fontFor(cache, family, style)
	local key = family .. "|" .. style
	if cache[key] ~= nil then return cache[key] end
	local path, face, score, coords = findFont(family, style)
	local F = false
	if path then
		local why
		F, why = Font.load(path, face, coords)
		if not F then print("[Text to Shape] " .. tostring(why)); F = false end
		if F and score == 1 then print("[Text to Shape] Note: no \"" .. style .. "\" file for " .. family .. ", using its regular outlines") end
		if F and F.t.fvar and not coords then print("[Text to Shape] Note: no named style \"" .. style .. "\" in the variable font " .. family .. ", using its default outlines") end
	else
		print("[Text to Shape] Couldn't find the font file for \"" .. family .. " " .. style .. "\"")
	end
	cache[key] = F
	return F
end

-- Kerning as Text+ applies it. Text+ kerns some fonts that carry no kerning data
-- at all (Open Sans from Windows: T-A, A-V, T-o ...), so pairs are measured on a
-- temporary Text+ (kerning on vs off, right-aligned so the left edge moves by
-- the kerning), at a large size for sub-unit precision. Cached per font.
local PROBE_W, PROBE_SIZE = 4096, 0.25
local kernProbe, kernMeasured = nil, {}

local function probeLeft()
	local okv, img = pcall(function() return kernProbe.Output:GetValue(comp.CurrentTime) end)
	local d = okv and img and img.DataWindow
	if d and d[1] and d[3] > d[1] then return d[1] end
	return nil
end

local function measuredKerning(family, style, F, a, b)
	local fk = family .. "|" .. style
	kernMeasured[fk] = kernMeasured[fk] or {}
	local key = a .. ":" .. b
	local v = kernMeasured[fk][key]
	if v then return v end
	if not kernProbe then
		kernProbe = comp:AddTool("TextPlus", -32768, -32768)
		if not kernProbe then return nil end
		kernProbe:SetAttrs({ TOOLS_Name = "GO_KernProbe_" .. tostring(math.random(100000, 999999)) })
		kernProbe.UseFrameFormatSettings = 0
		kernProbe.Width = PROBE_W
		kernProbe.Height = 2048
		kernProbe.Size = PROBE_SIZE
		kernProbe.HorizontalLeftCenterRight = 1
	end
	kernProbe.Font = family
	kernProbe.Style = style
	kernProbe.StyledText = utf8char(a) .. utf8char(b)
	kernProbe.UseFontKerning = 1
	local l1 = probeLeft()
	kernProbe.UseFontKerning = 0
	local l0 = probeLeft()
	if not l1 or not l0 then return nil end
	local pxPerUnit = PROBE_W * 0.8 * PROBE_SIZE / (F.ascent - F.descent)
	-- right-aligned: kerning k moves the left edge by -k
	v = math.floor((l0 - l1) / pxPerUnit + 0.5)
	kernMeasured[fk][key] = v
	return v
end

local function endKernProbe()
	if kernProbe then pcall(function() kernProbe:Delete() end) end
	kernProbe = nil
end

-- 3D turn. Measured: y up, z away from the viewer; Rotation Order 0..5 names the axes from the
-- first turn to the last
local ROT_ORDER = { [0] = "XYZ", "XZY", "YXZ", "YZX", "ZXY", "ZYX" }
local function turnFunc(ax, ay, az, order)
	local ang = { X = math.rad(ax or 0), Y = math.rad(ay or 0), Z = math.rad(az or 0) }
	local seq = ROT_ORDER[floor((order or 0) + 0.5)] or "XYZ"
	local function turn(x, y, z)
		for a in seq:gmatch(".") do
			local c, s = math.cos(ang[a]), math.sin(ang[a])
			if a == "X" then y, z = y * c - z * s, y * s + z * c
			elseif a == "Y" then x, z = x * c + z * s, z * c - x * s
			else x, y = x * c - y * s, x * s + y * c end
		end
		return x, y, z
	end
	local xx, yx, zx = turn(1, 0, 0)
	local xy, yy, zy = turn(0, 1, 0)
	local xz, yz, zz = turn(0, 0, 1)
	return function(x, y, z)
		return x * xx + y * xy + z * xz, x * yx + y * yy + z * yz, x * zx + y * zy + z * zz
	end
end

-- a Text+ transform (size, shear, rotate around pivot, then offset) as a point function.
-- Points only carry a z once something 3D has touched them; without one all of this stays 2D
local function tfFunc(tf, pvx, pvy)
	if (tf.angX or 0) ~= 0 or (tf.angY or 0) ~= 0 or (tf.offZ or 0) ~= 0 then
		local turn, pvz = turnFunc(tf.angX, tf.angY, tf.angZ, tf.order), tf.pivZ or 0
		return function(x, y, z)
			x, y = (x - pvx) * tf.szX, (y - pvy) * tf.szY
			x, y = x - tf.shX * y, y - tf.shY * x
			x, y, z = turn(x, y, (z or 0) - pvz)
			return pvx + x + tf.offX, pvy + y + tf.offY, pvz + z + (tf.offZ or 0)
		end
	end
	if tf.szX == 1 and tf.szY == 1 and tf.shX == 0 and tf.shY == 0 and tf.angZ == 0 and tf.offX == 0 and tf.offY == 0 then
		return function(x, y, z) return x, y, z end
	end
	local a = math.rad(tf.angZ)
	local ca, sa = math.cos(a), math.sin(a)
	return function(x, y, z)
		x, y = x - pvx, y - pvy
		x, y = x * tf.szX, y * tf.szY
		x, y = x - tf.shX * y, y - tf.shY * x
		x, y = x * ca - y * sa, x * sa + y * ca
		return pvx + x + tf.offX, pvy + y + tf.offY, z
	end
end

-- one contour through a perspective map: f also returns w (1 + Perspective * z), which makes every
-- curve a rational one. Ends and tangents are exact; a curve is split until the plain cubic
-- stays within PERSP_TOL (width units) of it. nil when a point is at or behind the camera
local PERSP_TOL, PERSP_NEAR = 0.00004, 0.02
local behindNoted = false
local function mapPersp(c, f, nc)
	local n, behind = #c, false
	local function hom(x, y)
		local px, py, w = f(x, y)
		if not (w > PERSP_NEAR) then behind = true end
		return { px * w, py * w, w }
	end
	local function mid(a, b) return { (a[1] + b[1]) / 2, (a[2] + b[2]) / 2, (a[3] + b[3]) / 2 } end
	local function curve(p0, p1, p2, p3, depth)
		local last = nc[#nc]
		local x0, y0, x3, y3 = p0[1] / p0[3], p0[2] / p0[3], p3[1] / p3[3], p3[2] / p3[3]
		local x1, y1 = x0 + (p1[1] - p1[3] * x0) / p0[3], y0 + (p1[2] - p1[3] * y0) / p0[3]
		local x2, y2 = x3 + (p2[1] - p2[3] * x3) / p3[3], y3 + (p2[2] - p2[3] * y3) / p3[3]
		local off = 0
		for k = 1, 3 do
			local t = k / 4
			local w = cubicPoint(p0[3], p1[3], p2[3], p3[3], t)
			local dx = cubicPoint(p0[1], p1[1], p2[1], p3[1], t) / w - cubicPoint(x0, x1, x2, x3, t)
			local dy = cubicPoint(p0[2], p1[2], p2[2], p3[2], t) / w - cubicPoint(y0, y1, y2, y3, t)
			off = math.max(off, dx * dx + dy * dy)
		end
		if off > PERSP_TOL * PERSP_TOL and depth < 8 then
			local a, b, e = mid(p0, p1), mid(p1, p2), mid(p2, p3)
			local ab, be = mid(a, b), mid(b, e)
			local m = mid(ab, be)
			curve(p0, a, ab, m, depth + 1)
			curve(m, be, e, p3, depth + 1)
			return
		end
		last.ox, last.oy = x1, y1
		nc[#nc + 1] = { x = x3, y = y3, ix = x2, iy = y2 }
	end
	local ends = {}
	for i, nd in ipairs(c) do ends[i] = hom(nd.x, nd.y) end
	nc[1] = { x = ends[1][1] / ends[1][3], y = ends[1][2] / ends[1][3] }
	for i, a in ipairs(c) do
		local b, p0, p3 = c[i % n + 1], ends[i], ends[i % n + 1]
		if a.ox or b.ix then
			local p1, p2 = a.ox and hom(a.ox, a.oy) or p0, b.ix and hom(b.ix, b.iy) or p3
			if behind then return nil end
			curve(p0, p1, p2, p3, 0)
		else nc[#nc + 1] = { x = p3[1] / p3[3], y = p3[2] / p3[3] } end
	end
	if behind then return nil end
	-- the last piece came back to the first point
	nc[1].ix, nc[1].iy = nc[#nc].ix, nc[#nc].iy
	nc[#nc] = nil
	return nc
end

-- nil when part of it would be at or behind the camera (3D only)
local function mapContours(cs, f)
	local out = {}
	for ci, c in ipairs(cs) do
		local nc = { mark = c.mark }
		if c[1] and select(3, f(c[1].x, c[1].y)) then
			if not mapPersp(c, f, nc) then
				if not behindNoted then
					behindNoted = true
					print("[Text to Shape] Note: 3D moves part of the text up to or behind the camera; those letters are left out")
				end
				return nil
			end
			out[ci] = nc
			goto continue
		end
		for k, nd in ipairs(c) do
			local n = {}
			n.x, n.y = f(nd.x, nd.y)
			if nd.ix then n.ix, n.iy = f(nd.ix, nd.iy) end
			if nd.ox then n.ox, n.oy = f(nd.ox, nd.oy) end
			nc[k] = n
		end
		out[ci] = nc
		::continue::
	end
	return out
end

-- transform of one shading element (its own Offset / Pivot / Rotation / Shear / Size), measured:
-- works like the Characters transform but inside it, around the same pivot; Offset and Pivot
-- are in units of Size on letters and character borders, in frame widths on larger borders
-- (Offset Z measured, Pivot Z taken to be the same). Elements have no Rotation Order: X, Y, Z
local function elementTf(e, box, size)
	local u = (box.kind == "char") and size or 1
	return tfFunc({ szX = e.szX, szY = e.szY, shX = e.shX, shY = e.shY, angZ = e.angZ, offX = e.offX * u, offY = e.offY * u,
		angX = e.angX, angY = e.angY, offZ = (e.offZ or 0) * u, pivZ = (e.pivZ or 0) * u },
		box.cx + e.pivX * u, box.cy + e.pivY * u)
end
local function elementReshapes(e, L)
	return e.szX ~= 1 or e.szY ~= 1 or e.shX ~= 0 or e.shY ~= 0 or e.angZ ~= 0
		or (e.angX or 0) ~= 0 or (e.angY or 0) ~= 0 or (e.offZ or 0) ~= 0
		-- in perspective an offset isn't a plain shift of the letter any more
		or ((e.offX ~= 0 or e.offY ~= 0) and select(3, L.xf(0, 0)) ~= nil)
end

-- position and direction at a distance along the layout's circle or path, relative to Center
-- (width units); nil for the straight layouts
local function pathFunc(d)
	local segs, total, start, closed = {}, 0, 0, false
	local function add(x0, y0, x1, y1)
		local dx, dy = x1 - x0, y1 - y0
		local l = math.sqrt(dx * dx + dy * dy)
		if l > 1e-9 then segs[#segs + 1] = { x = x0, y = y0, tx = dx / l, ty = dy / l, len = l, s = total }; total = total + l end
	end
	if d.layoutType == 2 then
		-- always a true circle, Layout Width across: Text+ leaves Layout Height unused (measured).
		-- Distances count along each line's own baseline, so its height changes the radius
		local r = d.pathW / 2
		if r <= 0 then return nil end
		return function(u, base)
			local a = u / math.max(1e-6, r + base)
			return r * math.sin(a), r * math.cos(a), math.cos(a), -math.sin(a)
		end
	elseif d.layoutType == 3 and d.path then
		local ys = d.h / d.w -- path points are fractions of the frame's width and height
		local P = d.path.points
		local n = #P
		closed = d.path.closed
		for i = 1, closed and n or n - 1 do
			local a, b = P[i], P[i % n + 1]
			local ax, ay, bx, by = a.X, a.Y * ys, b.X, b.Y * ys
			local x1, y1 = ax + (a.RX or 0), ay + (a.RY or 0) * ys
			local x2, y2 = bx + (b.LX or 0), by + (b.LY or 0) * ys
			local straight = (a.RX or 0) == 0 and (a.RY or 0) == 0 and (b.LX or 0) == 0 and (b.LY or 0) == 0
			local steps = straight and 1 or 200
			local px, py = ax, ay
			for k = 1, steps do
				local t = k / steps
				local x, y = cubicPoint(ax, x1, x2, bx, t), cubicPoint(ay, y1, y2, by, t)
				add(px, py, x, y); px, py = x, y
			end
		end
		start = d.pathPos * total
	else return nil end
	if #segs == 0 then return nil end
	return function(u)
		local at = start + u
		if closed then at = at % total end
		local lo, hi = 1, #segs
		while lo < hi do
			local m = floor((lo + hi) / 2)
			if segs[m].s + segs[m].len < at then lo = m + 1 else hi = m end
		end
		local g = segs[lo] -- before the start and past the end the line runs straight on
		return g.x + g.tx * (at - g.s), g.y + g.ty * (at - g.s), g.tx, g.ty
	end
end

-- lays the text out; returns list of letters:
--  { cp, index, contours (width units, frame centre origin, y up), style, em }
local function layoutText(d)
	local fonts = {}
	behindNoted = false
	local baseF = fontFor(fonts, d.font, d.style)
	if not baseF then return nil, "couldn't find the font file for \"" .. d.font .. " " .. d.style .. "\"" end

	local cps = codepoints(d.text:gsub("\r\n", "\n"):gsub("\r", "\n"))
	local styles = charStyles(d, #cps)

	-- split into lines; every item remembers its character index
	local lines, cur = {}, {}
	for i, cp in ipairs(cps) do
		if cp == 10 then lines[#lines + 1] = cur; cur = {} else cur[#cur + 1] = { cp = cp, index = i - 1 } end
	end
	lines[#lines + 1] = cur

	local laid, blockW = {}, 0
	local function measure(items)
		local x, prevG, prevF, prevCp, prevSt = 0, nil, nil, nil, nil
		local segs = { { first = 1 } }
		for ii, it in ipairs(items) do
			if it.cp == 9 then
				segs[#segs].width = x; segs[#segs].last = ii - 1
				segs[#segs + 1] = { first = ii + 1 }
				x, prevG, prevF, prevCp = 0, nil, nil, nil
			end
			local st = styles[it.index]
			local F = fontFor(fonts, st.font, st.style) or baseF
			local sw = 0.8 * st.size / (F.ascent - F.descent)
			local g = F:glyphIndex(it.cp)
			if prevG then
				x = x + (prevSt.cs - 1) * prevSt.size -- a character's spacing follows it (measured)
				if d.kerning == 1 and prevF == F then
					local k = nil
					if comp and d.measureKerning ~= false and it.cp > 32 and prevCp > 32 then
						local okk, kv = pcall(measuredKerning, st.font, st.style, F, prevCp, it.cp)
						if okk then k = kv end
					end
					if k == nil then k = F:kerning(prevG, g) end
					-- Force Monospaced: kerning counts as part of the letter's advance (measured)
					local ks = items[ii - 1].sw -- the first letter of the pair sets the size (measured)
					x = x + k * ks * (1 - (d.mono or 0))
					items[ii - 1].kx = -k * ks * (d.mono or 0) / 2
					items[ii - 1].kp = k * ks * (1 - (d.mono or 0)) / 2 -- and moves its centre
				end
			end
			it.F, it.g, it.sw, it.x, it.st = F, g, sw, x, st
			it.adv, it.dx, it.kx, it.kp = F:advance(g) * sw, 0, 0, 0
			if (d.mono or 0) ~= 0 then
				-- Force Monospaced blends every advance towards the font's average character width
				-- (OS/2 xAvgCharWidth), the glyph centred in it (measured)
				local cell = it.adv + (F:averageWidth() * sw - it.adv) * d.mono
				it.dx, it.adv = (cell - it.adv) / 2, cell
			end
			if it.cp == 32 then it.adv = it.adv * st.ws end
			if it.cp == 9 then it.adv = 0 else
				x = x + it.adv
				prevG, prevF, prevCp, prevSt = g, F, it.cp, st
			end
		end
		segs[#segs].width = x; segs[#segs].last = #items
		return segs
	end

	-- Text Box, measured: words that don't fit go to the next line; a word wider than the whole
	-- box is broken between letters, starting where it stands; spaces around a break don't count
	local box = d.layoutType == 1 and { w = d.pathW, h = d.pathH * d.h / d.w } or nil
	local boxMode = box and (d.wrap or d.clip)
	if box and d.wrap then
		local wrapped = {}
		for _, items in ipairs(lines) do
			local tab = false
			for _, it in ipairs(items) do if it.cp == 9 then tab = true end end
			measure(items)
			local s, word = 1, 1 -- first item of the current line / of the current word
			local function cut(e) -- items s .. e-1 become a line
				local piece = {}
				for i = s, e - 1 do piece[#piece + 1] = items[i] end
				piece.soft = true
				wrapped[#wrapped + 1] = piece
				s = e
			end
			for i, it in ipairs(items) do
				if tab then break end
				if it.cp ~= 32 then
					if i == 1 or items[i - 1].cp == 32 then word = i end
					if i > s and it.x + it.adv - items[s].x > box.w + 1e-6 then
						local last = i
						while items[last + 1] and items[last + 1].cp ~= 32 do last = last + 1 end
						local long = items[last].x + items[last].adv - items[word].x > box.w + 1e-6
						cut((long or word <= s) and i or word)
					end
				end
			end
			cut(#items + 1)
			wrapped[#wrapped].soft = false
		end
		lines = wrapped
	end
	for li, items in ipairs(lines) do
		local segs = measure(items)
		if boxMode and #segs == 1 then
			local last, spaces = 0, {}
			for i, it in ipairs(items) do if it.cp ~= 32 then last = i end end
			segs[1].width = last > 0 and items[last].x + items[last].adv or 0
			for i = 1, last do if items[i].cp == 32 then spaces[#spaces + 1] = i end end
			-- H Justify widens the spaces of every line except a paragraph's last (measured)
			if d.wrap and items.soft and d.justH ~= 0 and #spaces > 0 then
				local add, sum, si = (box.w - segs[1].width) * d.justH / #spaces, 0, 1
				for i, it in ipairs(items) do
					it.x = it.x + sum
					if spaces[si] == i then it.adv = it.adv + add; sum = sum + add; si = si + 1 end
				end
				segs[1].width = segs[1].width + sum
			end
		end
		-- tabs (measured): the text before the first tab follows the anchor as if it were alone;
		-- the text after the n-th tab sits at Center + Tab n Position, aligned by Tab n Alignment
		-- (-1 left, 0 centred, 1 right)
		local w0 = segs[1].width
		local lead = (d.hAnchor < 0 and 0) or (d.hAnchor > 0 and w0) or w0 / 2
		for si = 2, #segs do
			local sg, tb = segs[si], d.tabs and d.tabs[math.min(si - 1, 8)] or { pos = (si - 1) / 8, align = 0 }
			local sx = lead + tb.pos - (tb.align + 1) / 2 * sg.width
			for ii = sg.first, sg.last do items[ii].x = items[ii].x + sx end
		end
		laid[li] = { items = items, width = w0 }
		if w0 > blockW then blockW = w0 end
	end

	-- every line has its own ascent (up), descent (dn) and cap block (T), from its largest letters; the
	-- distance between two baselines is the upper line's descent plus the lower line's ascent (measured;
	-- a line break's own size doesn't count, a space's does)
	local n = #laid
	for _, L in ipairs(laid) do
		local up, dn, lt, h = 0, 0, 0, 0
		local function count(F, size)
			local k = 0.8 * size / (F.ascent - F.descent)
			up, dn = math.max(up, F.ascent * k), math.max(dn, math.abs(F.descent) * k)
			lt = math.max(lt, (F.upm - math.abs(F.descent)) * k)
			h = math.max(h, 0.8 * size)
		end
		for _, it in ipairs(L.items) do count(it.F, it.st.size) end
		if #L.items == 0 then count(baseF, d.size) end
		L.up, L.dn, L.T, L.h = up, dn, lt, h
	end
	local drop, stack = { 0 }, 0 -- baseline of line i below the first; heights of all lines but the first
	for li = 2, n do
		local above, L = laid[li - 1], laid[li]
		local more = (d.ls - 1) * above.h -- Line Spacing scales the height of the upper line's largest size (measured)
		drop[li] = drop[li - 1] + above.dn + L.up + more
		stack = stack + L.up + L.dn + more
	end
	local T = laid[1].T
	if boxMode then blockW = box.w end
	local cxw = d.cx - 0.5
	local cyw = (d.cy - 0.5) * d.h / d.w
	local blockLeft
	if d.hAnchor < 0 then blockLeft = cxw
	elseif d.hAnchor > 0 then blockLeft = cxw - blockW
	else blockLeft = cxw - blockW / 2 end
	local b0
	local dir = -1
	if d.baseFirst == 1 then b0 = cyw; dir = 1 -- Text+ stacks the other lines upwards here (measured)
	elseif d.vAnchor < 0 then b0 = cyw - T
	elseif d.vAnchor > 0 then b0 = cyw + stack
	else b0 = cyw - (T - stack) / 2 end
	local baseOf = function(li) return b0 + dir * drop[li] end
	if box then
		-- the anchors sit on the box edges; Center is the middle of the box
		local top, bottom = cyw + box.h / 2, cyw - box.h / 2
		if d.hAnchor < 0 then blockLeft = cxw - box.w / 2
		elseif d.hAnchor > 0 then blockLeft = cxw + box.w / 2 - blockW end
		if d.baseFirst == 1 then if boxMode then b0 = cyw - T end
		elseif not boxMode then
			if d.vAnchor < 0 then b0 = top - T elseif d.vAnchor > 0 then b0 = bottom + stack end
		else
			-- with Wrap or Clip on, lines count from ascent to descent
			local up, dn, all = laid[1].up, laid[n].dn, drop[n]
			if d.vAnchor < 0 then b0 = top - up
			elseif d.vAnchor > 0 then b0 = bottom + dn + all
			else b0 = cyw + (all + up + dn) / 2 - up end
			if d.justV ~= 0 and n > 1 then
				local extra = (box.h - up - dn - all) / (n - 1)
				baseOf = function(li)
					local y = b0 - drop[li]
					return y + (top - up - drop[li] - (li - 1) * extra - y) * d.justV
				end
			end
		end
	end

	local lang = math.rad(d.angleZ or 0)
	local lca, lsa = math.cos(lang), math.sin(lang)

	-- Layout Size and Rotation around the Layout Pivot. Measured: the pivot sits at half its
	-- distance from the middle, and the text moves along by that same half
	local lsz = d.layoutSize or 1
	local lax, lay = ((d.layoutPivX or 0.5) - 0.5) / 2, ((d.layoutPivY or 0.5) - 0.5) / 2 * d.h / d.w
	-- 3D: Pivot Z is a plain pivot (measured). Then Center Z, and last of all the
	-- perspective, around the middle of the frame (measured)
	local laz, cz, persp = (d.layoutPivZ or 0), d.centerZ or 0, d.perspective or 1
	local l3 = (d.angleX or 0) ~= 0 or (d.angleY or 0) ~= 0 or cz ~= 0 or laz ~= 0
	local turnL = turnFunc(d.angleX, d.angleY, d.angleZ, d.rotOrder)
	local function rotL(x, y, z)
		if z or l3 then
			x, y, z = turnL((x - cxw - lax) * lsz, (y - cyw - lay) * lsz, ((z or 0) - laz) * lsz)
			local w = 1 + persp * (z + laz + cz)
			return (cxw + x + 2 * lax) / w, (cyw + y + 2 * lay) / w, w
		end
		if lang == 0 and lsz == 1 and lax == 0 and lay == 0 then return x, y end
		local dx, dy = (x - cxw - lax) * lsz, (y - cyw - lay) * lsz
		return cxw + dx * lca - dy * lsa + 2 * lax, cyw + dx * lsa + dy * lca + 2 * lay
	end
	-- Circle and Path: every character keeps its shape and is moved and turned as a whole;
	-- the middle of its advance lies on the line, by distance along the line from the anchor
	-- (circle: from the top, clockwise; path: from Position on Path). Measured
	local curve = pathFunc(d)
	local function onCurve(u0, base)
		if not curve then return function(x, y, z) return x, y, z end end
		local px, py, tx, ty = curve(u0, base)
		return function(x, y, z)
			local dx, dy = x - cxw - u0, y - cyw
			return cxw + px + dx * tx - dy * ty, cyw + py + dx * ty + dy * tx, z
		end
	end
	local function chain(...)
		local fs = { ... }
		return function(x, y, z)
			for _, f in ipairs(fs) do x, y, z = f(x, y, z) end
			return x, y, z
		end
	end
	-- vertical extent of a character's border box: descent .. ascent of its font (measured)
	local function vext(it) return math.abs(it.F.descent) * it.sw, it.F.ascent * it.sw end

	-- Border boxes (Text+ Border Fill / Outline), measured: character boxes = advance
	-- width x (descent .. ascent), no box for spaces; word / line / text boxes add the
	-- font's descent left and right. Each moves with the transforms above its level.
	local boxes = { words = {}, lines = {}, text = nil }
	local textBox = { x0 = blockLeft, x1 = blockLeft + blockW, y0 = nil, y1 = nil, margin = 0, xf = rotL, kind = "text", letters = {},
		cx = blockLeft + blockW / 2, cy = b0 + (T + dir * stack) / 2 } -- element pivot: middle of the text block

	local letters = {}
	for li, L in ipairs(laid) do
		-- lines follow the H anchor: left anchor = left-aligned, right = right-aligned, else centred
		local x0
		if d.hAnchor < 0 then x0 = blockLeft
		elseif d.hAnchor > 0 then x0 = blockLeft + blockW - L.width
		else x0 = blockLeft + (blockW - L.width) / 2 end
		local by = baseOf(li)
		-- line transform: first character's styling, pivot = middle of the line on the baseline
		local ltf = (L.items[1] and L.items[1].st.ltf) or d.lineTf
		local lpx, lpy = x0 + L.width / 2 + ltf.pivX, by + ltf.pivY
		local place3 = tfFunc(ltf, lpx, lpy)
		local lineBox = { x0 = x0, x1 = x0 + L.width, y0 = by, y1 = by, margin = 0, xf = chain(place3, rotL), kind = "line", letters = {}, cx = x0 + L.width / 2, cy = by }
		-- words: runs of non-space characters; each remembers its extent on the line
		local wordOf, wstart = {}, nil
		for ii, it in ipairs(L.items) do
			if it.cp == 32 or it.cp == 9 then wstart = nil
			else
				-- with mixed letters (measured): a word's box takes its height and side margin from the
				-- word's first letter; line and text boxes are as high as their largest letters, but
				-- their side margin also comes from the first letter
				local dn, up = vext(it)
				if not wstart then
					wstart = { x0 = it.x, x1 = it.x + it.adv, first = it, kind = "word", letters = {}, margin = dn, y0 = by - dn, y1 = by + up }
					boxes.words[#boxes.words + 1] = wstart
				else wstart.x1 = it.x + it.adv end
				wordOf[ii] = wstart
				if lineBox.y1 == lineBox.y0 then lineBox.margin = dn end
				lineBox.tall = math.max(lineBox.tall or 0, 0.8 * it.st.size)
				lineBox.y0 = math.min(lineBox.y0, by - dn); lineBox.y1 = math.max(lineBox.y1, by + up)
			end
		end
		for _, W in ipairs(boxes.words) do
			if not W.xf and W.y0 then
				local wtf = W.first.st.wtf
				local wpx, wpy = x0 + (W.x0 + W.x1) / 2 + wtf.pivX, by + wtf.pivY
				W.place2 = tfFunc(wtf, wpx, wpy)
				W.xf = chain(W.place2, place3, rotL)
				W.cx, W.cy = x0 + (W.x0 + W.x1) / 2, by
				W.x0, W.x1 = x0 + W.x0, x0 + W.x1
			end
		end
		if lineBox.y1 > lineBox.y0 then
			boxes.lines[#boxes.lines + 1] = lineBox
			if not textBox.y1 then textBox.y1, textBox.margin = lineBox.y1, lineBox.margin end
			-- the last line counts from its tallest ascent down by the height of its largest size; with
			-- mixed fonts that is less than its own line box (measured)
			textBox.y0 = lineBox.y1 - lineBox.tall
		end
		for ii, it in ipairs(L.items) do
			local src = it.F:contours(it.g)
			if #src > 0 and it.cp ~= 9 then
				local tf, sw = it.st.tf, it.sw
				local ox = x0 + it.x
				-- character pivot: middle of its advance, on the baseline (measured), plus Pivot
				local pvx, pvy = ox + it.adv / 2 + it.kp + tf.pivX, by + tf.pivY
				-- word transform: the word's first character's styling, pivot = middle of the word
				local W = wordOf[ii]
				local wtf = W and W.first.st.wtf or d.wordTf
				local place1 = tfFunc(tf, pvx, pvy)
				local place2 = W and W.place2 or function(x, y, z) return x, y, z end
				local xfAll = chain(place1, place2, place3, onCurve(ox + it.adv / 2 + it.kp - cxw, by - cyw), rotL)
				local dn, up = vext(it)
				local charBox = { x0 = ox + it.kx, x1 = ox + it.kx + it.adv, y0 = by - dn, y1 = by + up, margin = 0, xf = xfAll, kind = "char", cx = ox + it.adv / 2 + it.kp, cy = by }
				local raw = mapContours(src, function(fx, fy) return ox + it.dx + it.kx + fx * sw, by + fy * sw end)
				if box and d.clip then
					-- Clip hides every letter that sticks out of the box (measured)
					local b
					for _, c in ipairs(raw) do b = bounds(sampleContour(c, 6), b) end
					if b[1] < cxw - box.w / 2 or b[3] > cxw + box.w / 2 or b[2] < cyw - box.h / 2 or b[4] > cyw + box.h / 2 then goto behind end
				end
				for _, what in ipairs({ "Underline", "Strikeout" }) do
					if (what == "Underline" and it.st.underline) or (what == "Strikeout" and it.st.strikeout) then
						local top, thick = it.F:lineMetrics(what)
						if top then
							local y1, y0 = by + top * sw, by + (top - thick) * sw
							raw[#raw + 1] = { mark = what, { x = ox + it.kx, y = y0 }, { x = ox + it.kx, y = y1 }, { x = ox + it.kx + it.adv, y = y1 }, { x = ox + it.kx + it.adv, y = y0 } }
						end
					end
				end
				local cs = mapContours(raw, xfAll)
				if not cs then goto behind end
				local Lt = {
					cp = it.cp, index = it.index, contours = cs, style = it.st,
					em = it.F.upm * sw * math.sqrt(math.abs(tf.szX * tf.szY)),
					box = charBox, word = W, line = lineBox, raw = raw, xf = xfAll,
				}
				letters[#letters + 1] = Lt
				charBox.letters = { #letters }
				if W then table.insert(W.letters, #letters) end
				table.insert(lineBox.letters, #letters)
				table.insert(textBox.letters, #letters)
				::behind::
			end
		end
	end
	if textBox.y0 then
		if d.baseFirst == 1 then
			-- Text+ keeps the text box where the normal, centred layout would put it (measured)
			local bn = cyw - (T - stack) / 2
			textBox.y1 = bn + (textBox.y1 - b0)
			textBox.y0 = bn - drop[n] + (textBox.y0 - baseOf(n))
		end
		boxes.text = textBox
	end
	-- Write On: character i of n (line breaks count) shows between Start and End, rounded up (measured)
	local ws, we = d.woStart or 0, d.woEnd or 1
	if ws > 0 or we < 1 then
		local i0, i1, vis = math.ceil(#cps * ws - 1e-6), math.ceil(#cps * we - 1e-6), {}
		for _, L in ipairs(letters) do if L.index >= i0 and L.index < i1 then vis[#vis + 1] = L end end
		letters = vis
	end
	return letters, nil, { path = baseF.path, font = baseF, boxes = boxes }
end

-- ===========================================================================
-- node building
-- ===========================================================================
local function fmtName(cp)
	if (cp >= 48 and cp <= 57) or (cp >= 65 and cp <= 90) or (cp >= 97 and cp <= 122) then return string.char(cp) end
	return string.format("U%04X", cp)
end

local function polyPoints(c, px, py)
	-- c: contour in width units; returns Fusion Points relative to (px, py).
	-- Every contour is written counter-clockwise: sMerge fills overlapping shapes by winding,
	-- so letters running in opposite directions would cancel out where they overlap
	if signedArea(sampleContour(c, 6)) < 0 then
		local rev = {}
		for i = #c, 1, -1 do
			local nd = c[i]
			rev[#rev + 1] = { x = nd.x, y = nd.y, ix = nd.ox, iy = nd.oy, ox = nd.ix, oy = nd.iy }
		end
		c = rev
	end
	local pts = {}
	for i, nd in ipairs(c) do
		local X, Y = nd.x - px, (nd.y - py)
		local p = { X = X, Y = Y }
		local curved = false
		if nd.ix then p.LX, p.LY = nd.ix - nd.x, (nd.iy - nd.y); curved = true else p.LX, p.LY = 0, 0 end
		if nd.ox then p.RX, p.RY = nd.ox - nd.x, (nd.oy - nd.y); curved = true else p.RX, p.RY = 0, 0 end
		if not curved then p.Linear = true end
		pts[i] = p
	end
	return pts
end

-- node names start with the letter: its character and position (E2 = second letter, an E).
-- Fusion names can't hold symbols or start with a digit, so those are spelled out
local CHAR_WORDS = {
	[33] = "Exclam", [34] = "Quote", [35] = "Hash", [36] = "Dollar", [37] = "Percent", [38] = "And", [39] = "Apostrophe",
	[40] = "ParenL", [41] = "ParenR", [42] = "Star", [43] = "Plus", [44] = "Comma", [45] = "Dash", [46] = "Dot", [47] = "Slash",
	[58] = "Colon", [59] = "Semicolon", [60] = "Less", [61] = "Equal", [62] = "Greater", [63] = "Question", [64] = "At",
	[91] = "BracketL", [92] = "Backslash", [93] = "BracketR", [95] = "Underscore", [123] = "BraceL", [124] = "Bar", [125] = "BraceR", [126] = "Tilde",
	[0xC4] = "Ae", [0xD6] = "Oe", [0xDC] = "Ue", [0xE4] = "ae", [0xF6] = "oe", [0xFC] = "ue", [0xDF] = "ss", [0xA9] = "Copyright", [0xAE] = "Registered",
	[0x2013] = "Dash", [0x2014] = "Dash", [0x2018] = "Apostrophe", [0x2019] = "Apostrophe", [0x201C] = "Quote", [0x201D] = "Quote", [0x201E] = "Quote", [0x2026] = "Dots", [0x20AC] = "Euro",
}
local function letterLabel(cp, li)
	if (cp >= 65 and cp <= 90) or (cp >= 97 and cp <= 122) then return string.char(cp) .. li end
	if cp >= 48 and cp <= 57 then return "Num" .. string.char(cp) .. "_" .. li end
	return (CHAR_WORDS[cp] or string.format("U%04X", cp)) .. "_" .. li
end

-- while building, nodes have long internal names; this remembers what each one is
local nodeInfo = {} -- internal name -> { part =, word =, k = }

local function I(v) return { __ctor = "Input", Value = v } end
local function Conn(op, src) return { __ctor = "Input", SourceOp = op, Source = src or "Output" } end
local function FuID(s) return { __ctor = "FuID", [1] = s } end

-- flow grid: one column = one node width, one row = one node height (with gaps)
local GRID_X, GRID_Y = 110, 33 -- 1 node width, 1 flow row (rows snap to whole units)
local function makeGrid(x0, y0)
	return function(col, row) return { __ctor = "OperatorInfo", Pos = { [1] = x0 + col * GRID_X, [2] = y0 + row * GRID_Y } } end
end

-- letter pivot = centre of its bounding box (width units)
local function letterPivot(L)
	local b
	for _, c in ipairs(L.contours) do if not c.mark then b = bounds(sampleContour(c, 6), b) end end
	return (b[1] + b[3]) / 2, (b[2] + b[4]) / 2, b
end

-- while building: sideways shift of a node inside its column, and how wide each column is
local cellDx, colWidth = {}, {}
-- output name of a letter's curves -> its separate parts, for letters with an underline or strikeout
local crossParts = {}

-- nodes of one glyph: one sPolygon per contour (Center = glyph centre, points around it),
-- holes cut with sBoolean; returns the output name and the next free row. Laid out so every
-- wire is straight: the main outline runs up column 0, holes and extra parts come in from
-- the right on the row of the node that uses them
local function glyphNodes(tools, contours, lname, col, row, P, color)
	local px, py = letterPivot({ contours = contours })
	local info = classify(contours)
	-- a block = some nodes with { dx, down from the output } positions, its width and height
	local function moveInto(dst, src, dx, dy)
		for nm, c in pairs(src.cells) do dst.cells[nm] = { c[1] + dx, c[2] + dy } end
		dst.w = math.max(dst.w, src.w + dx)
		dst.h = math.max(dst.h, src.h + dy)
	end
	local step = 0
	local kinds = {}
	local function kind(name, what)
		kinds[what] = kinds[what] or {}
		table.insert(kinds[what], name)
	end
	local function chain(blocks, label)
		if #blocks == 1 then return blocks[1] end
		-- one sMerge takes them all: the first comes from below, the last from the right, any
		-- others slant in from the lower right
		step = step + 1
		local m = lname .. "_" .. label .. step
		local out = { name = m, cells = { [m] = { 0, 0 } }, w = 1, h = 1 }
		local ins, x = {}, 0
		for i, bl in ipairs(blocks) do
			ins["Input" .. i] = Conn(bl.name)
			moveInto(out, bl, x, i == #blocks and 0 or (#blocks > 2 and 2 or 1))
			x = x + bl.w
		end
		tools[m] = { __ctor = "sMerge", Inputs = ins }
		kind(m, label == "Holes" and "Holes" or "Parts")
		return out
	end
	local adds, holes = {}, {}
	for ci, c in ipairs(contours) do
		local sname = (#contours == 1) and lname or (lname .. "_c" .. ci)
		tools[sname] = {
			__ctor = "sPolygon",
			Inputs = {
				Polyline = I({ __ctor = "Polyline", Closed = true, Points = polyPoints(c, px, py) }),
				Center = I({ [1] = px, [2] = py }),
				Red = I(color.r), Green = I(color.g), Blue = I(color.b), Alpha = I(color.a),
			},
		}
		local block = { name = sname, cells = { [sname] = { 0, 0 } }, w = 1, h = 1 }
		local inf = info[ci]
		if inf.add then adds[#adds + 1] = { ci = ci, block = block }; kind(sname, c.mark or "Curve")
		elseif inf.owner then
			kind(sname, "Hole")
			holes[inf.owner] = holes[inf.owner] or {}
			table.insert(holes[inf.owner], block)
		else tools[sname] = nil end
	end
	-- every outline minus its own holes, then all of them together
	local parts = {}
	for _, ad in ipairs(adds) do
		local bl = ad.block
		if holes[ad.ci] then
			local hole = chain(holes[ad.ci], "Holes")
			step = step + 1
			local bname = (#adds == 1) and lname or (lname .. "_Cut" .. step)
			tools[bname] = {
				__ctor = "sBoolean",
				Inputs = {
					Operation = I(FuID("Subtract")), StyleMode = I(FuID("Keep")),
					Input1 = Conn(bl.name), Input2 = Conn(hole.name),
				},
			}
			kind(bname, "Cut")
			local out = { name = bname, cells = { [bname] = { 0, 0 } }, w = 1, h = 1 }
			moveInto(out, bl, 0, 1)
			moveInto(out, hole, bl.w, 0)
			bl = out
		end
		parts[#parts + 1] = bl
	end
	local all = chain(parts, "Merge")
	for _, c in ipairs(contours) do
		if c.mark then
			local list = {}
			for i, bl in ipairs(parts) do list[i] = bl.name end
			crossParts[all.name] = list
			break
		end
	end
	for what, names in pairs(kinds) do
		for i, nm in ipairs(names) do nodeInfo[nm] = { part = what .. (#names > 1 and i or "") } end
	end
	local acc = all.name
	for nm, c in pairs(all.cells) do
		tools[nm].ViewInfo = P(col, row + all.h - 1 - c[2])
		cellDx[nm] = c[1]
	end
	colWidth[col] = all.w
	row = row + all.h
	return acc, row
end

-- one sPolygon per contour (Offset = letter centre, points around it, so Size/Rotation pivot
-- on the letter), holes cut with sBoolean; returns tools and the output name of every letter
local function buildShapes(letters, base, P, color, needGlyph)
	local tools, outs, maxRow = {}, {}, 0
	for li, L in ipairs(letters) do
		local lname = string.format("%s_%02d_%s", base, li, fmtName(L.cp))
		local col, row = li - 1, 0
		if needGlyph and not needGlyph(L) then
			-- only borders on this letter: no curves, its pillar starts with the border box
			outs[li] = { name = nil, lname = lname, col = col, row = 0 }
			goto continue
		end
		local acc
		acc, row = glyphNodes(tools, L.contours, lname, col, row, P, color)
		outs[li] = { name = acc, lname = lname, col = col, row = row }
		if row > maxRow then maxRow = row end
		::continue::
	end
	return tools, outs, maxRow
end

-- border box of a character / word / line / text as a closed contour (final coordinates).
-- Extend (measured): character boxes grow by Extend * Size^2 per side, word / line / text
-- boxes by Extend * Size (plus their descent margin). Round: corner radius = Round * Size,
-- at most half the shorter side, at every level (measured on rotated boxes with AutoDomain).
local function boxContour(box, e, size)
	-- Extend set by character styling only moves the left and top edges in Text+; right and
	-- bottom keep the Inspector's value (measured). The outline starts at the top left (with round
	-- corners: where the left edge ends) and runs clockwise, which decides where dashes begin (measured)
	local u, mg = size, box.margin
	if box.kind == "char" then u, mg = size * size, 0 end
	local hR, vB = e.extHBase or e.extH, e.extVBase or e.extV
	local x0, x1 = box.x0 - mg - e.extH * u, box.x1 + mg + hR * u
	local y0, y1 = box.y0 - vB * u, box.y1 + e.extV * u
	if x1 <= x0 or y1 <= y0 then return nil end
	local r = math.min(math.max(0, e.round or 0) * size, math.min(x1 - x0, y1 - y0) / 2)
	local pts = {}
	if r <= 0 then
		pts = { { x = x0, y = y1 }, { x = x1, y = y1 }, { x = x1, y = y0 }, { x = x0, y = y0 } }
	else
		local k = 0.5523 * r -- circle-arc handle length
		local function add(x, y, ix, iy, ox, oy) pts[#pts + 1] = { x = x, y = y, ix = ix, iy = iy, ox = ox, oy = oy } end
		add(x0, y1 - r, nil, nil, x0, y1 - r + k)
		add(x0 + r, y1, x0 + r - k, y1, nil, nil); add(x1 - r, y1, nil, nil, x1 - r + k, y1)
		add(x1, y1 - r, x1, y1 - r + k, nil, nil); add(x1, y0 + r, nil, nil, x1, y0 + r - k)
		add(x1 - r, y0, x1 - r + k, y0, nil, nil); add(x0 + r, y0, nil, nil, x0 + r - k, y0)
		add(x0, y0 + r, x0, y0 + r - k, nil, nil)
	end
	local etf = elementTf(e, box, size)
	local xf = function(x, y) return box.xf(etf(x, y)) end
	local m = mapContours({ pts }, xf)
	return m and m[1], { contours = { pts }, xf = xf }
end

-- the scale of a point function that only moves, turns and scales evenly; nil for anything else
local function evenScale(f)
	local x0, y0, z = f(0, 0)
	if z then return nil end
	local ax, ay = f(0.1, 0)
	local bx, by = f(0, 0.1)
	ax, ay, bx, by = (ax - x0) * 10, (ay - y0) * 10, (bx - x0) * 10, (by - y0) * 10
	local la, lb = math.sqrt(ax * ax + ay * ay), math.sqrt(bx * bx + by * by)
	if math.abs(la - lb) > 1e-5 or math.abs(ax * bx + ay * by) > 1e-5 then return nil end
	return la
end

-- "Adapt to Perspective" (measured): Text+ draws the outline on the flat, untransformed letter and
-- then puts it through every transform. When those bend, squeeze or shear it, no even stroke fits
local function warped(e, xf)
	return e.shape == 1 and e.adapt == 1 and evenScale(xf) == nil -- borders ignore it (measured)
end

-- the resolved style of one element for one letter (nil when the element is off for it)
local function letterElement(d, L, k)
	local g = d.elements[k]
	local o = L.style.el[k] or {}
	local enabled = g.enabled
	if o.enabled ~= nil then enabled = o.enabled end
	if not enabled then return nil end
	local e = {}
	for key, v in pairs(g) do e[key] = v end
	for key, v in pairs(o) do e[key] = v end
	e.extHBase, e.extVBase = g.extH, g.extV
	if d.layoutType >= 2 then e.level = 3 end -- on a circle or path Text+ draws every border per letter (measured)
	return e
end


-- ===========================================================================
-- main
-- ===========================================================================
local TEXT_TOOLS = { TextPlus = true, sText = true }
local function pickText()
	local t = comp.ActiveTool
	if t and TEXT_TOOLS[t:GetAttrs().TOOLS_RegID] then return t end
	for id in pairs(TEXT_TOOLS) do
		for _, v in pairs(comp:GetToolList(true, id) or {}) do return v end
	end
	return nil
end

local function toolPos(tool)
	local ok, st = pcall(function() return tool:SaveSettings() end)
	local vi = ok and st and st.Tools and st.Tools[tool.Name] and st.Tools[tool.Name].ViewInfo
	if vi and vi.Pos then return vi.Pos[1] or 0, vi.Pos[2] or 0 end
	return 0, 0
end

-- creates nodes from a settings table ({ name = { __ctor = id, Inputs =, ViewInfo = } }). Fusion's
-- own Paste rewrites the clipboard every time (and fills the Windows clipboard history), so the
-- nodes are added one by one: first all of them with their values, then the wires
local function makeNodes(tools, fx, fy)
	local made, names = {}, {}
	for name in pairs(tools) do names[#names + 1] = name end
	table.sort(names)
	for _, name in ipairs(names) do
		local def = tools[name]
		local p = def.ViewInfo and def.ViewInfo.Pos or { 0, 0 }
		local tl = comp:AddTool(def.__ctor, math.floor((fx or 0) + p[1] / 110), math.floor((fy or 0) + p[2] / 33))
		if not tl then error("couldn't add " .. tostring(def.__ctor)) end
		tl:SetAttrs({ TOOLS_Name = name })
		if tl.Name ~= name then error("couldn't name a node " .. name) end
		local ins, any = {}, false
		for k, v in pairs(def.Inputs or {}) do if not v.SourceOp then ins[k] = v; any = true end end
		if any then tl:LoadSettings({ Tools = { [name] = { __ctor = def.__ctor, Inputs = ins } } }) end
		made[name] = tl
	end
	for _, name in ipairs(names) do
		local wires = {}
		for k, v in pairs(tools[name].Inputs or {}) do if v.SourceOp then wires[#wires + 1] = k end end
		-- Input2 before Input10: a merge adds its next input when the last one is used
		table.sort(wires, function(a, b)
			local na, nb = tonumber(a:match("%d+$")) or 0, tonumber(b:match("%d+$")) or 0
			if na ~= nb then return na < nb end
			return a < b
		end)
		for _, k in ipairs(wires) do
			local v = tools[name].Inputs[k]
			local src = made[v.SourceOp] or comp:FindTool(v.SourceOp)
			if not src or not made[name]:ConnectInput(k, src) then error("couldn't connect " .. name .. "." .. k) end
		end
	end
	return made
end

local function run(args)
	args = args or {}
	local tool = args.tool and comp:FindTool(args.tool) or pickText()
	if not tool then
		print("[Text to Shape] Select a Text+ or sText node first.")
		return false, "no Text+ or sText selected"
	end
	local t = comp.CurrentTime
	local clock = (bmd and bmd.gettime) or os.clock
	local started = clock()
	-- make sure the Text+ has been evaluated (shading presets fill in their values lazily)
	if tool:GetAttrs().TOOLS_RegID == "TextPlus" then pcall(function() return tool.Output:GetValue(t) end) end
	local d = readTextPlus(tool, t)
	if d.layoutType == 3 and not d.path then print("[Text to Shape] Note: the layout path has no line yet; using Point placement.") end
	local okl, letters, err, meta = pcall(layoutText, d)
	endKernProbe()
	if not okl then letters, err = nil, tostring(letters) end
	if not letters then
		print("[Text to Shape] " .. err)
		return false, err
	end
	if #letters == 0 then return false, "no letters" end
	print(string.format("[Text to Shape] %s: %d letters", tool.Name, #letters))

	-- elements in drawing order (back to front)
	local order = {}
	for k = 1, 8 do order[#order + 1] = k end
	table.sort(order, function(a, b) return d.elements[a].priority < d.elements[b].priority end)

	local tx, ty = toolPos(tool)
	local P = makeGrid(tx, ty + 2 * GRID_Y)
	local base = "GO" -- internal names only; the real ones are given at the end
	local nL = #letters
	local tools, finalName

	do
		local geo, rows
		-- a letter only gets its curves when a fill or outline element draws it
		local function needGlyph(L)
			for _, k in ipairs(order) do
				local e = letterElement(d, L, k)
				if e and (e.shape == 0 or e.shape == 1) and not elementReshapes(e, L)
					and not (e.shape == 1 and (DASHES[e.lineStyle] or warped(e, L.xf)) and e.outsideOnly ~= 1) then return true end
			end
			return false
		end
		cellDx, colWidth, nodeInfo, crossParts = {}, {}, {}, {}
		tools, geo, rows = buildShapes(letters, base, P, { r = 1, g = 1, b = 1, a = 1 }, needGlyph)
		-- every node that belongs to one character goes in that character's pillar: the curves
		-- at the bottom, then one column per shading element. Pillars run left to right in text
		-- order (placed in the layout block below). While building, a column is just a number
		-- and rows count from the curves upwards
		local byElement = {}      -- element -> its branches { src, col }
		local colSeq, colGroup, colEnd = {}, {}, {} -- columns left to right, their letter/unit, rows used
		local sharedCol = {} -- columns that start from the letter's shared curves
		local nextCol = nL
		local function useCol(c, group) colSeq[#colSeq + 1] = c; colGroup[c] = group; return c end
		local function newCol(group) nextCol = nextCol + 1; return useCol(nextCol - 1, group) end
		local warned = {}
		-- outline (text or border) -> colour -> element offset, stacked down from (col, row)
		-- (ox, oy) = element offset in width units, already turned with the letter
		local JOIN = { [0] = 2, [1] = 1, [2] = 0, [3] = 3 } -- Text+ join value -> sOutline (measured)
		-- dashes and warped outlines are drawn straight from the contours, so they don't need the filled shape
		-- below them (except to cut the inside away)
		local function dashed(e) return (e.shape == 1 or e.shape == 3) and DASHES[e.lineStyle] ~= nil end
		local function standalone(e, xf) return (dashed(e) or warped(e, xf)) and e.outsideOnly ~= 1 end
		-- cs = the finished contours; plain = { contours, xf }: the untransformed ones and their transform
		local function styled(src, en, e, k, size, ox, oy, col, row, cs, plain)
			local word = (e.shape == 0 and "Fill") or (e.shape == 1 and "Outline") or "Border"
			local function note(tail, part) nodeInfo[en .. tail] = { word = word, k = k, part = part } end
			if e.shape == 1 or e.shape == 3 then
				-- Text+ outline is Thickness * Size wide in Text+ width units, centred on
				-- the edge, whatever the font (measured in pixels on text outlines)
				local warp = warped(e, plain.xf)
				local width = e.thickness * size * (warp and 1 or (e.shape == 1 and e.adapt == 1 and evenScale(plain.xf)) or d.layoutSize or 1)
				local dash = (warp or dashed(e)) and width > 0 and strokeShape(warp and plain.contours or cs, width, e.lineStyle, e.join, e.miterLimit)
				if warp then
					local m = dash and mapContours({ dash }, plain.xf)
					dash = m and m[1]
					if not dash then colEnd[col] = math.max(row, 1); return end
				end
				if dash then
					local b = bounds(sampleContour(dash, 3))
					local px, py = (b[1] + b[3]) / 2, (b[2] + b[4]) / 2
					tools[en .. "_Outline"] = {
						__ctor = "sPolygon",
						Inputs = { Polyline = I({ __ctor = "Polyline", Closed = true, Points = polyPoints(dash, px, py) }), Center = I({ [1] = px, [2] = py }) },
						ViewInfo = P(col, row),
					}
				else
					tools[en .. "_Outline"] = {
						__ctor = "sOutline",
						Inputs = { Thickness = I(width), JoinStyle = I(JOIN[e.join] or 1), MiterLimit = I(e.miterLimit), Input = Conn(src) },
						ViewInfo = P(col, row),
					}
				end
				note("_Outline", e.shape == 3 and "Outline" or "")
				row = row + 1
				if e.outsideOnly == 1 then
					note("_Outside", "Outside")
					-- where an underline or strikeout crosses the letter, Text+ doesn't cut the outline (measured)
					local cut, crossing = src, crossParts[src]
					for i = 2, crossing and #crossing or 0 do
						local nm = en .. "_Cross" .. (i - 1)
						tools[nm] = {
							__ctor = "sBoolean",
							Inputs = { Operation = I(FuID("Xor")), StyleMode = I(FuID("Keep")), Input1 = Conn(i == 2 and crossing[1] or cut), Input2 = Conn(crossing[i]) },
							ViewInfo = P(col, row),
						}
						note("_Cross" .. (i - 1), "Cross" .. (#crossing > 2 and i - 1 or ""))
						cut = nm; row = row + 1
					end
					tools[en .. "_Outside"] = {
						__ctor = "sBoolean",
						Inputs = { Operation = I(FuID("Subtract")), StyleMode = I(FuID("Keep")), Input1 = Conn(en .. "_Outline"), Input2 = Conn(cut) },
						ViewInfo = P(col, row),
					}
					src = en .. "_Outside"; row = row + 1
				else src = en .. "_Outline" end
			end
			local op = e.opacity or 1
			if e.fillType ~= 0 and not warned["fill" .. k] then
				warned["fill" .. k] = true
				print("[Text to Shape] Element " .. k .. ": image and gradient fills become the element's solid colour")
			end
			tools[en .. "_Color"] = {
				__ctor = "sChangeStyle",
				-- Opacity fades all four channels, Alpha only the alpha (measured)
				Inputs = { Red = I(e.r * op), Green = I(e.g * op), Blue = I(e.b * op), Alpha = I(e.a * op), Input = Conn(src) },
				ViewInfo = P(col, row),
			}
			note("_Color", e.shape == 0 and "" or "Color")
			src = en .. "_Color"; row = row + 1
			if ox ~= 0 or oy ~= 0 then
				tools[en .. "_Offset"] = {
					__ctor = "sTransform",
					Inputs = { XOffset = I(ox), YOffset = I(oy), Input = Conn(src) },
					ViewInfo = P(col, row),
				}
				note("_Offset", "Offset")
				src = en .. "_Offset"; row = row + 1
			end
			if e.softness and e.softness > 0 and not warned["soft" .. k] then
				warned["soft" .. k] = true
				print("[Text to Shape] Element " .. k .. ": softness isn't converted (vector output only)")
			end
			byElement[k] = byElement[k] or {}
			table.insert(byElement[k], { src = src, col = col })
			colEnd[col] = row
		end
		local function boxShape(name, box, e, size, col, row)
			local c, plain = boxContour(box, e, size)
			if not c then return nil end
			if standalone(e, plain.xf) then return { c }, 0, plain end
			nodeInfo[name] = { word = "Border", k = e.index, part = "Box" }
			local b = bounds(sampleContour(c, 6))
			local px, py = (b[1] + b[3]) / 2, (b[2] + b[4]) / 2
			tools[name] = {
				__ctor = "sPolygon",
				Inputs = {
					Polyline = I({ __ctor = "Polyline", Closed = true, Points = polyPoints(c, px, py) }),
					Center = I({ [1] = px, [2] = py }),
				},
				ViewInfo = P(col, row),
			}
			return { c }, 1, plain
		end
		-- word / line / text borders don't belong to one character: own column before their first letter
		local unitDone = {}
		local unitName = { word = "Word", line = "Line", text = "Text" }
		local unitCount = { word = 0, line = 0, text = 0 }
		for li, L in ipairs(letters) do
			local g = geo[li]
			-- a unit border's column has to come before this letter's own columns
			for _, k in ipairs(order) do
				local e = letterElement(d, L, k)
				if e and (e.shape == 2 or e.shape == 3) then
					local lvl = math.floor(e.level + 0.5)
					local unit = lvl < 3 and ((lvl == 2 and L.word) or (lvl == 1 and L.line) or (lvl <= 0 and meta.boxes.text)) or nil
					local key = unit and (tostring(unit) .. ":" .. k)
					if unit and not unitDone[key] then
						unitDone[key] = true
						if not unitDone[tostring(unit)] then
							unitDone[tostring(unit)] = true
							unitCount[unit.kind] = unitCount[unit.kind] + 1
						end
						local en = string.format("%s_%s%d_E%d_Border", base, unitName[unit.kind], unitCount[unit.kind], k)
						local cs, row, plain = boxShape(en .. "Box", unit, e, L.style.size, nextCol, 0)
						if cs then styled(en .. "Box", en, e, k, L.style.size, 0, 0, newCol(unit), row, cs, plain) end
					end
				end
			end
			for _, k in ipairs(order) do
				local e = letterElement(d, L, k)
				if e and (e.shape == 0 or e.shape == 1) then
					local en, size = string.format("%s_E%d", g.lname, k), L.style.size
					if elementReshapes(e, L) then
						-- the element has its own size / rotation / shear: it gets its own curves
						local etf = elementTf(e, L.box, size)
						local xf = function(x, y) return L.xf(etf(x, y)) end
						local cs = mapContours(L.raw, xf)
						if not cs then goto behind end
						local c = newCol(L)
						local src, row = nil, 0
						if not standalone(e, xf) then src, row = glyphNodes(tools, cs, en, c, 0, P, { r = 1, g = 1, b = 1, a = 1 }) end
						for nm in pairs(cellDx) do -- curves that belong to this element only
							if nodeInfo[nm] and (nm == en or nm:sub(1, #en + 1) == en .. "_") then
								nodeInfo[nm].word, nodeInfo[nm].k = e.shape == 0 and "Fill" or "Outline", k
							end
						end
						styled(src, en, e, k, size, 0, 0, c, row, cs, { contours = L.raw, xf = xf })
						::behind::
					else
						-- the offset turns and scales with the letter's own transforms (measured)
						local ax, ay = L.xf(0, 0)
						local bx, by = L.xf(e.offX * size, e.offY * size)
						local ox, oy = bx - ax, by - ay
						if e.offX == 0 and e.offY == 0 then ox, oy = 0, 0 end
						local plain = { contours = L.raw, xf = L.xf }
						if standalone(e, L.xf) then styled(nil, en, e, k, size, ox, oy, newCol(L), 0, L.contours, plain)
						else
							-- the first element sits right above the curves, more elements beside it
							local c = g.used and newCol(L) or useCol(g.col, L)
							g.branches = (g.branches or 0) + 1
							g.used = true
							sharedCol[c] = g
							styled(g.name, en, e, k, size, ox, oy, c, g.row, L.contours, plain)
							g.need = math.max(g.need or 0, colEnd[c] - g.row)
						end
					end
				elseif e and (e.shape == 2 or e.shape == 3) then
					if math.floor(e.level + 0.5) >= 3 then
						local en = string.format("%s_E%d_Border", g.lname, k)
						local cs, row, plain = boxShape(en .. "Box", L.box, e, L.style.size, nextCol, 0)
						if cs then styled(en .. "Box", en, e, k, L.style.size, 0, 0, newCol(L), row, cs, plain) end
					end
				end
			end
		end
		-- layout. Text+ draws each element for all letters, back element first, so every
		-- element gets one sMerge that takes all its letters in text order, centred above the
		-- pillars. With several elements those merges meet in one more sMerge above them
		local rowsUsed = {}
		for _, k in ipairs(order) do if byElement[k] then rowsUsed[#rowsUsed + 1] = k end end
		local nRows = #rowsUsed
		if nRows == 0 then return false, "no shading element to convert" end
		local wide = nRows > 1
		for _, w in pairs(colWidth) do if w > 1 then wide = true end end
		-- columns from left to right. The curves of a letter can be several columns wide; the
		-- element columns that start from them stand above that, everything else beside it
		local X, right = {}, 0
		local group, gx, curvesRight
		for _, c in ipairs(colSeq) do
			if colGroup[c] ~= group then
				gx = right + ((group and wide) and 0.5 or 0) -- half a node between letters
				group, curvesRight = colGroup[c], gx
			end
			local g = sharedCol[c]
			if g then
				X[c] = gx
				gx = gx + 1
				if c == g.col then curvesRight = X[c] + (colWidth[c] or 1) end
			else
				X[c] = math.max(gx, curvesRight)
				gx = X[c] + (colWidth[c] or 1)
			end
			right = math.max(right, gx, curvesRight)
		end
		-- merges: where they sit and what feeds them
		local function snap(v) return math.floor(v * 2 + 0.5) / 2 end -- flow positions snap to half units
		local mid, reach, anyMerge = snap((right - 1) / 2), 0, false
		local shapeOut
		local ends = {}
		for ri, k in ipairs(rowsUsed) do
			local list = byElement[k]
			local mx = mid
			if #list > 1 then
				anyMerge = true
				mx = mid + (ri - (nRows + 1) / 2)
				mx = snap(mx)
				local mname = (nRows == 1) and (base .. "_Letters") or (base .. "_Merge" .. k)
				local ins = {}
				for i, br in ipairs(list) do ins["Input" .. i] = Conn(br.src) end
				tools[mname] = { __ctor = "sMerge", Inputs = ins }
				ends[ri] = { name = mname, x = mx }
			else ends[ri] = { name = list[1].src } end
			for _, br in ipairs(list) do reach = math.max(reach, math.abs(X[br.col] - mx)) end
		end
		-- rows between the merges and the pillars: enough for the outermost wire to clear its
		-- neighbour's node
		local mergeRow = (nRows > 1 and anyMerge) and 2 or 0
		local single = nRows == 1 and not anyMerge
		local top = single and 0 or (mergeRow + math.max(2, math.min(16, math.ceil(reach * 0.75))))
		local merges = {}
		for _, e in ipairs(ends) do if e.x then merges[e.name] = P(e.x, mergeRow) end end
		for name, def in pairs(tools) do
			if merges[name] then def.ViewInfo = merges[name]
			else
				local p = def.ViewInfo.Pos
				local c = math.floor((p[1] - tx) / GRID_X + 0.5)
				local r = math.floor((p[2] - ty) / GRID_Y - 2 + 0.5)
				local g = sharedCol[c]
				local down -- rows below the pillar's top
				if g then
					-- branches start on the same row; with several, a free row for the wires to spread
					down = g.need - 1 - (r - g.row)
					if r < g.row and g.branches > 1 then down = down + 1 end
				else down = colEnd[c] - 1 - r end
				def.ViewInfo = P(X[c] + (cellDx[name] or 0), top + down)
			end
		end
		shapeOut = ends[1].name
		local x = single and right or (mid + 1)
		if nRows > 1 then
			shapeOut = base .. "_Letters"
			local ins = {}
			for i, e in ipairs(ends) do ins["Input" .. i] = Conn(e.name) end
			tools[shapeOut] = { __ctor = "sMerge", Inputs = ins, ViewInfo = P(mid, 0) }
		end
		if d.isShape then
			finalName = shapeOut -- an sText is a shape itself: end in a shape too
		else
			finalName = base .. "_Out"
			tools[finalName] = {
				__ctor = "sRender",
				Inputs = { UseFrameFormatSettings = I(0), Width = I(d.w), Height = I(d.h), Input = Conn(shapeOut) },
				ViewInfo = P(x, 0),
			}
		end
	end

	-- final names: letter first, then what the node is (E2_Curve, E2_Fill, B1_Hole);
	-- nodes for the whole text start with the Text+ name (Text1_Shapes, Text1_Render). With several shading
	-- elements the element number is added (E2_Fill1, E2_Outline2). If a name is already taken,
	-- e.g. on a second run, the whole set gets _2, _3 ...
	do
		local ownText = args.prefix or tool.Name
		local pre = args.prefix and (args.prefix .. "_") or ""
		local usedK, nK = {}, 0
		for _, inf in pairs(nodeInfo) do
			if inf.k and not usedK[inf.k] then usedK[inf.k] = true; nK = nK + 1 end
		end
		local labels = {}
		for li, L in ipairs(letters) do labels[L] = letterLabel(L.cp, li) end
		local short = {}
		for name in pairs(tools) do
			local inf = nodeInfo[name] or {}
			local rel = name:sub(#base + 2)
			local li, unit, un = tonumber(rel:match("^(%d+)_")), rel:match("^(%u%l+)(%d+)_E")
			local owner
			if li then owner = labels[letters[li]]
			elseif unit then owner = (unit == "Text") and "WholeText" or (unit .. un) end
			if owner then
				short[name] = pre .. owner .. "_" .. (inf.word or "") .. ((inf.k and nK > 1) and inf.k or "") .. (inf.part or "")
			elseif rel == "Out" then short[name] = ownText .. "_Render"
			elseif rel == "Letters" then short[name] = ownText .. "_Shapes"
			else short[name] = ownText .. "_" .. rel end
		end
		local suffix, try = "", 1
		while true do
			local taken = false
			for _, nm in pairs(short) do if comp:FindTool(nm .. suffix) then taken = true; break end end
			if not taken then break end
			try = try + 1; suffix = "_" .. try
		end
		local renamed = {}
		for name, def in pairs(tools) do
			for _, i in pairs(def.Inputs or {}) do
				if type(i) == "table" and i.SourceOp and short[i.SourceOp] then i.SourceOp = short[i.SourceOp] .. suffix end
			end
			local new = short[name] .. suffix
			if renamed[new] then error("two nodes named " .. new) end
			renamed[new] = def
		end
		tools, finalName = renamed, short[finalName] .. suffix
	end

	comp:Lock()
	comp:StartUndo("Text to Shape")
	local ok, perr = pcall(function()
		local fx, fy
		pcall(function() fx, fy = comp.CurrentFrame.FlowView:GetPos(tool) end)
		makeNodes(tools, (fx or 0) - tx / 110, (fy or 0) - ty / 33)
	end)
	if ok then
		-- exact places under the Text+
		-- (flow units: one node column = 110 Pos units, one row = 33)
		pcall(function()
			local fv = comp.CurrentFrame.FlowView
			-- placing nodes can shift the whole flow's coordinates halfway through, so read the
			-- positions back and repeat until every node sits where it should
			for _ = 1, 6 do
				local fx, fy = fv:GetPos(tool)
				if not fx then return end
				local moved = 0
				for name, def in pairs(tools) do
					local tl = comp:FindTool(name)
					local p = def.ViewInfo and def.ViewInfo.Pos
					if tl and p then
						local wx, wy = fx + (p[1] - tx) / 110, fy + (p[2] - ty) / 33
						local x, y = fv:GetPos(tl)
						if not x or abs(x - wx) > 0.3 or abs(y - wy) > 0.3 then fv:SetPos(tl, wx, wy); moved = moved + 1 end
					end
				end
				if moved == 0 then break end
			end
		end)
	end
	if ok then
		-- a hidden mark on each node instead of a tag in its name
		for name in pairs(tools) do
			local tl = comp:FindTool(name)
			if tl then pcall(function() tl:SetData("GlyphOutliner", tool.Name) end) end -- data key keeps the old name, so nodes made before the rename are still recognised
		end
	end
	comp:EndUndo(true)
	comp:Unlock()
	if not ok then
		print("[Text to Shape] Couldn't create the nodes: " .. tostring(perr))
		return false, tostring(perr)
	end
	local n = 0
	for _ in pairs(tools) do n = n + 1 end
	print(string.format("[Text to Shape] Added %d nodes in %.1f seconds, output: %s", n, clock() - started, finalName))
	return true, finalName, { letters = #letters, nodes = n, font = meta.path }
end

if GO_LIB then
	GO_LIB = { Font = Font, findFont = findFont, fontNamesInFile = fontNamesInFile, fontDirs = fontDirs, buildFontIndex = buildFontIndex, layoutText = layoutText, classify = classify, sampleContour = sampleContour, strokeShape = strokeShape, bounds = bounds }
elseif GO_ARGS then
	GO_RESULT = { run(GO_ARGS) }
else
	run()
end
