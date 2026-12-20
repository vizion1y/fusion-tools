--[[
  Toggle Normalize Splines
  Normalizes the animation curves of the selected tools to 0..1 in the Spline Editor
  (like "Normalize" in After Effects). Run again to restore. Nothing selected = restore all.
  While normalized the comp renders wrong values.
]]

local USE_BUTTON = true   -- button window (Resolve/Fusion Studio only), false = run once

local KEY        = "NormalizeSplines"         
local TILE_KEY   = "NormalizeSplines.TileColor"
local WARN_COLOR = { R = 0.95, G = 0.25, B = 0.65 }

local SPLINE_VIEW_NAMES = { "SplineView", "SplineEditor", "Spline", "SplineEditorView", "CurveView" }

local comp = comp or fusion:GetCurrentComp()

local function regID(tool)
  local a = tool:GetAttrs()
  return a and a.TOOLS_RegID
end

local function toList(t)
  local out = {}
  for _, v in pairs(t or {}) do table.insert(out, v) end
  return out
end

local function clearData(obj, key)
  pcall(function() obj:SetData(key, nil) end)
  local left = obj:GetData(key)
  if left ~= nil and left ~= false then
    pcall(function() obj:SetData(key, false) end)
  end
end

-- GetData returns no value (not nil) for a missing key, so store it before type()
local function isNormalized(spline)
  local d = spline:GetData(KEY)
  return type(d) == "table"
end

local MODIFIER_IDS
local function isModifier(tool)
  if not MODIFIER_IDS then
    MODIFIER_IDS = {}
    pcall(function()
      for _, r in pairs(fusion:GetRegList(fusion.CT_Modifier) or {}) do
        MODIFIER_IDS[r:GetAttrs().REGS_ID] = true
      end
    end)
  end
  return MODIFIER_IDS[regID(tool)] == true
end

-- The Spline Editor draws Range/5 of a control as 1.0, so store 0..Range/5 to see 0..1
local function displayUnit(inputAttrs)
  local lo, hi = inputAttrs.INPN_MinScale, inputAttrs.INPN_MaxScale
  if type(lo) == "number" and type(hi) == "number" and math.abs(hi - lo) > 1e-9 then
    return (hi - lo) / 5
  end
  return 1
end

local function collectCurves(tools)
  local list, seenCurve, seenTool = {}, {}, {}

  local function walk(tool, owner)
    local toolName = tool:GetAttrs().TOOLS_Name
    if seenTool[toolName] then return end
    seenTool[toolName] = true

    for _, inp in pairs(tool:GetInputList() or {}) do
      local ia  = inp:GetAttrs() or {}
      local out = inp:GetConnectedOutput()
      local src = out and out:GetTool()

      if src and ia.INPS_DataType ~= "LookUpTable" then
        if regID(src) == "BezierSpline" then
          local curveName = src:GetAttrs().TOOLS_Name
          -- Path Displacement is already 0..1 and breaks when rewritten
          if not seenCurve[curveName] and ia.INPS_ID ~= "Displacement" then
            seenCurve[curveName] = true
            table.insert(list, {
              tool   = owner,
              label  = (tool ~= owner and (toolName .. ".") or "") .. (ia.INPS_Name or ia.INPS_ID),
              spline = src,
              unit   = displayUnit(ia),
            })
          end
        elseif isModifier(src) then
          walk(src, owner)
        end
      end
    end
  end

  for _, tool in ipairs(tools) do walk(tool, tool) end
  return list
end

local function readKeys(spline)
  local keys = spline:GetKeyFrames()
  if type(keys) ~= "table" or next(keys) == nil then return nil end
  for _, k in pairs(keys) do
    if type(k) ~= "table" or type(k[1]) ~= "number" then return nil end
  end
  return keys
end

-- Handles are offsets relative to their key: scale only, never shift
local function remapKeys(keys, mapValue, handleScale)
  local out = {}
  for t, k in pairs(keys) do
    local nk = {}
    for field, v in pairs(k) do nk[field] = v end
    nk[1] = mapValue(k[1])
    if type(k.LH) == "table" then nk.LH = { k.LH[1], k.LH[2] * handleScale } end
    if type(k.RH) == "table" then nk.RH = { k.RH[1], k.RH[2] * handleScale } end
    out[t] = nk
  end
  return out
end

-- Delete + set; SetKeyFrames(keys, true) alone lost the handles
local function writeKeys(spline, keys)
  local first, last = math.huge, -math.huge
  for t in pairs(keys) do
    first = math.min(first, t)
    last  = math.max(last, t)
  end
  spline:DeleteKeyFrames(first - 1, last + 1)
  spline:SetKeyFrames(keys, false)
end

local function markTool(tool)
  pcall(function()
    local stored = tool:GetData(TILE_KEY)
    if stored == nil or stored == false then
      local c = tool.TileColor
      tool:SetData(TILE_KEY, type(c) == "table" and c or "none")
    end
    tool.TileColor = WARN_COLOR
  end)
end

local function unmarkTool(tool)
  pcall(function()
    local c = tool:GetData(TILE_KEY)
    if c == nil or c == false then return end
    if type(c) == "table" then tool.TileColor = c else tool.TileColor = nil end
  end)
  clearData(tool, TILE_KEY)
end

local function normalize(curves)
  local count, touched = 0, {}
  for _, c in ipairs(curves) do
    if not isNormalized(c.spline) then
      local keys = readKeys(c.spline)
      if not keys then
        print(("[Normalize] Skipped %s.%s (could not read keys)"):format(c.tool.Name, c.label))
      else
        local lo, hi = math.huge, -math.huge
        for _, k in pairs(keys) do
          lo = math.min(lo, k[1])
          hi = math.max(hi, k[1])
        end
        local range = hi - lo
        if math.abs(range) < 1e-9 then
          print(("[Normalize] Skipped %s.%s (flat curve)"):format(c.tool.Name, c.label))
        else
          local unit = c.unit
          writeKeys(c.spline, remapKeys(keys,
            function(v) return (v - lo) / range * unit end,
            unit / range))
          c.spline:SetData(KEY, { min = lo, max = hi, unit = unit })
          touched[c.tool] = true
          count = count + 1
        end
      end
    end
  end
  for tool in pairs(touched) do markTool(tool) end
  return count
end

local function restore(curves)
  local count, touched = 0, {}
  for _, c in ipairs(curves) do
    local d = c.spline:GetData(KEY)
    if type(d) == "table" then
      local keys = readKeys(c.spline)
      if keys then
        local range, unit = d.max - d.min, d.unit or 1
        writeKeys(c.spline, remapKeys(keys,
          function(v) return d.min + v / unit * range end,
          range / unit))
      end
      clearData(c.spline, KEY)
      touched[c.tool] = true
      count = count + 1
    end
  end
  for tool in pairs(touched) do unmarkTool(tool) end
  return count
end

-- comp:DoAction only reaches the focused panel, so target the Spline Editor view
local function fitSplineEditor()
  local frame
  pcall(function() frame = comp.CurrentFrame end)
  if not frame then return end
  for _, name in ipairs(SPLINE_VIEW_NAMES) do
    local view
    pcall(function() view = frame[name] end)
    if view then pcall(function() view:DoAction("View_Zoom_Fit", {}) end) end
  end
end

local function allTools()      return toList(comp:GetToolList(false)) end
local function selectedTools() return toList(comp:GetToolList(true))  end

local function countNormalized()
  comp = fusion:GetCurrentComp()
  if not comp then return 0 end
  local n = 0
  for _, c in ipairs(collectCurves(allTools())) do
    if isNormalized(c.spline) then n = n + 1 end
  end
  return n
end

local function selectionIsNormalized()
  comp = fusion:GetCurrentComp()
  if not comp then return false end
  for _, c in ipairs(collectCurves(selectedTools())) do
    if isNormalized(c.spline) then return true end
  end
  return false
end

local function apply(mode, curves)
  comp:StartUndo(mode == "normalize" and "Normalize Splines" or "Restore Normalized Splines")
  comp:Lock()
  local n = (mode == "normalize") and normalize(curves) or restore(curves)
  comp:Unlock()
  comp:EndUndo(true)

  if n == 0 then
    print("[Normalize] Nothing to do. Select tools with animated inputs.")
  else
    fitSplineEditor()
    print(("[Normalize] %s %d curve(s)."):format(mode == "normalize" and "Normalized" or "Restored", n))
  end
end

local function toggle()
  comp = fusion:GetCurrentComp()
  if not comp then print("[Normalize] No comp open."); return end

  local selected = selectedTools()
  if #selected == 0 then
    apply("restore", collectCurves(allTools()))
    return
  end

  local curves = collectCurves(selected)
  local mode = "normalize"
  for _, c in ipairs(curves) do
    if isNormalized(c.spline) then mode = "restore"; break end
  end
  apply(mode, curves)
end

local function restoreAll()
  comp = fusion:GetCurrentComp()
  if not comp then print("[Normalize] No comp open."); return end
  apply("restore", collectCurves(allTools()))
end

local function productName()
  local name
  pcall(function()
    local r = resolve or bmd.scriptapp("Resolve")
    if r then name = r:GetProductName() end
  end)
  if not name then
    pcall(function()
      if not fusion:GetAttrs().FUSIONB_IsResolve then name = "Fusion Studio" end
    end)
  end
  return name or "unknown"
end

local function uiAvailable()
  local name = productName()
  if name ~= "unknown" and not name:find("Studio") then return false, name end
  local ok = pcall(function()
    assert(fu.UIManager)
    assert(bmd.UIDispatcher(fu.UIManager))
  end)
  return ok, name
end

local function runWindow()
  local ui   = fu.UIManager
  local disp = bmd.UIDispatcher(ui)

  local win = disp:AddWindow({
    ID = "NormalizeWin",
    WindowTitle = "Normalize Splines",
    Geometry = { 800, 400, 260, 120 },
    ui:VGroup{
      ui:Button{ ID = "Toggle",     Text = "Normalize",   MinimumSize = { 220, 36 } },
      ui:Button{ ID = "RestoreAll", Text = "Restore all" },
      ui:Label { ID = "Status",     Text = "", Alignment = { AlignHCenter = true } },
    },
  })
  local itm = win:GetItems()

  local function refresh()
    itm.Toggle.Text = selectionIsNormalized() and "Restore" or "Normalize"
    local n = countNormalized()
    itm.Status.Text = (n == 0) and "Nothing normalized"
      or ("%d curve(s) normalized - renders wrong!"):format(n)
  end

  function win.On.Toggle.Clicked(ev)     toggle();     refresh() end
  function win.On.RestoreAll.Clicked(ev) restoreAll(); refresh() end
  function win.On.NormalizeWin.Close(ev) disp:ExitLoop()         end

  pcall(function()
    ui:AddNotify("Comp_Activate_Tool")
    function disp.On.Comp_Activate_Tool(ev) refresh() end
  end)

  refresh()
  win:Show()
  disp:RunLoop()
  win:Hide()
end

if USE_BUTTON then
  local ok, name = uiAvailable()
  if ok then
    runWindow()
  else
    print(("[Normalize] Button window needs Resolve Studio / Fusion Studio (found: %s). Running once."):format(name))
    toggle()
  end
else
  toggle()
end
