-- Tether: Link Selected
-- Puts every selected tool into one link group (saved in each tool's data, so it saves with the comp).
-- If some selected tools are already linked, everything joins that group.
-- Afterwards the group is selected and Combine Selected Tools is switched on.

local KEY = "ParentLink.Group"   -- name from when this was called Parent Link, kept so saved links still work

-- Each linked tool gets a comment line "Tether: Link 1, 7 nodes" so the link shows in the node view.
-- Any comment text you wrote yourself is kept; only that line is added, updated or removed.
-- (Same function in Tether - Unlink Selected.lua.)
function UpdateLinkComments(comp, KEY)
  -- the comment line, also with the old name
  local function isMark(line) return line:match("^Tether: .-, %d+ nodes$") or line:match("^Parent Link: .-, %d+ nodes$") end
  local tools = comp:GetToolList(false)
  local size = {}
  for _, t in ipairs(tools) do
    local g = t:GetData(KEY)
    if g then size[g] = (size[g] or 0) + 1 end
  end
  for _, t in ipairs(tools) do
    pcall(function()
      local old = t:GetInput("Comments") or ""
      local lines = {}
      for line in (old .. "\n"):gmatch("(.-)\r?\n") do
        if not isMark(line) then table.insert(lines, line) end
      end
      while #lines > 0 and lines[#lines] == "" do table.remove(lines) end
      local g = t:GetData(KEY)
      if g then table.insert(lines, string.format("Tether: %s, %d nodes", g, size[g])) end
      local new = table.concat(lines, "\n")
      if new ~= old then t:SetInput("Comments", new) end
    end)
  end
end

local selected = comp:GetToolList(true)
local count = 0
for _ in pairs(selected) do count = count + 1 end
if count < 2 then
  print("[Tether] Select at least two tools to link.")
  return
end

-- Use an existing group if one of the selected tools has one, else make a new name.
local group
local mergeGroups = {}
for _, t in pairs(selected) do
  local g = t:GetData(KEY)
  if g then
    if not group then group = g end
    mergeGroups[g] = true
  end
end
if not group then
  local n = 0
  for _, t in ipairs(comp:GetToolList(false)) do
    local g = t:GetData(KEY)
    local num = g and tonumber(tostring(g):match("^Link (%d+)$"))
    if num and num > n then n = num end
  end
  group = "Link " .. (n + 1)
end

comp:StartUndo("Tether: Link")
-- Pull in every tool from any group being merged.
for _, t in ipairs(comp:GetToolList(false)) do
  local g = t:GetData(KEY)
  if g and mergeGroups[g] then t:SetData(KEY, group) end
end
for _, t in pairs(selected) do t:SetData(KEY, group) end
UpdateLinkComments(comp, KEY)
comp:EndUndo(true)

-- Combine off, select the whole group, Combine on (see Select Linked for why in that order).
-- The group is remembered so the auto-off in Tether.fu switches Combine off once the selection leaves it.
local OWNED = "Tether.CombineOwned"
local inspector = comp.CurrentFrame:GetViewList().Tools
fu:SetData(OWNED, nil)
if fu:GetPrefs("Global.Controls.Combining") then inspector:DoAction("Inspector_Combining", {}) end
local flow = comp.CurrentFrame.FlowView
local active = comp.ActiveTool
local members = 0
for _, t in ipairs(comp:GetToolList(false)) do
  if t:GetData(KEY) == group then flow:Select(t, true); members = members + 1 end
end
if active then comp:SetActiveTool(active) end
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
print(string.format("[Tether] %d tools linked as \"%s\".", members, group))
