-- Tether: Select Linked
-- Selects every tool linked to the active tool and switches Combine Selected Tools on.
-- Also runs from the node right-click menu (Script > Tether - Select Linked), where `tool` is the clicked node.
-- Alt+click / Ctrl+Alt+F12 run an inline copy of this in Config\Tether.fu (faster than starting a script).
-- Speed notes (measured 2026-12-20, 4-node group): almost all of the ~150 ms is Resolve rebuilding the Inspector.
-- Combine state comes from a pref (reading the action list costs ~150 ms), and the selection is only changed
-- where it differs, since clearing and reselecting makes the Inspector rebuild several times.

local KEY = "ParentLink.Group"

local start = tool or comp.ActiveTool
if not start then
  for _, t in pairs(comp:GetToolList(true)) do start = t; break end
end
if not start then
  print("[Tether] Click a linked tool first.")
  return
end

local group = start:GetData(KEY)
if not group then
  print("[Tether] " .. start.Name .. " isn't linked to anything.")
  return
end

-- Combine off, change the selection, Combine on (switching it on first makes every added node redraw the
-- combined Inspector, ~600 ms). Combine has to go on after Resolve has redrawn the Inspector for the new
-- selection, so this script waits 100 ms; the hotkey version in Config\Tether.fu can't wait inside Resolve
-- and gets a second key (Ctrl+Alt+F8) from the click helper instead.
-- The group is remembered in OWNED: the auto-off in Config\Tether.fu switches Combine off again as soon
-- as the node selection changes away from that group. It's cleared first so the auto-off stays quiet meanwhile.
local OWNED = "Tether.CombineOwned"
local inspector = comp.CurrentFrame:GetViewList().Tools
fu:SetData(OWNED, nil)
if fu:GetPrefs("Global.Controls.Combining") then inspector:DoAction("Inspector_Combining", {}) end

local flow = comp.CurrentFrame.FlowView
local selected = {}
for _, t in pairs(comp:GetToolList(true)) do selected[t.Name] = t end

for _, t in ipairs(comp:GetToolList(false)) do
  local name = t.Name
  if t:GetData(KEY) == group then
    if not selected[name] then flow:Select(t, true) end
    selected[name] = nil
  end
end
-- Anything still listed was selected but isn't in the group.
for _, t in pairs(selected) do flow:Select(t, false) end

if comp.ActiveTool ~= start then comp:SetActiveTool(start) end
bmd.wait(0.1)   -- let Resolve redraw the Inspector for the new selection first, or it keeps showing one tool
inspector:DoAction("Inspector_Combining", {})
fu:SetData(OWNED, group)
-- Windows: lets the click helper send the Ctrl/Shift+click Combine check while Tether has Combine on.
pcall(function()
  local ffi = require("ffi")
  if ffi.os ~= "Windows" then return end
  pcall(ffi.cdef, "void *OpenEventA(uint32_t access, int inherit, const char *name);")
  pcall(ffi.cdef, "int SetEvent(void *h);")
  pcall(ffi.cdef, "int CloseHandle(void *h);")
  local h = ffi.C.OpenEventA(0x0002, 0, "Local\\TetherCombineOwned")
  if h ~= nil then ffi.C.SetEvent(h); ffi.C.CloseHandle(h) end
end)
-- Timing log for the Alt+click path without the helper (Mac/Linux, or Windows with Tether.BuiltinClick set):
-- with app data "Tether.Log" set to a file path, writes how long the click took.
local clickTime, logPath = fu:GetData("Tether.ClickTime"), fu:GetData("Tether.Log")
if clickTime and logPath then
  local w = io.open(logPath, "a")
  if w then
    w:write(string.format("%.4f click->combined %.0f ms, %d selected\n", bmd.gettime(), (bmd.gettime() - clickTime) * 1000,
      (function() local n = 0 for _ in pairs(comp:GetToolList(true)) do n = n + 1 end return n end)()))
    w:close()
  end
end
fu:SetData("Tether.ClickTime", nil)
