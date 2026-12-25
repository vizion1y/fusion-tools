-- Tether: Toggle Link (Alt+L)
-- If every selected tool is already in the same link group, unlink them.
-- Otherwise link the selection (joining an existing group if one of them has one).

local KEY = "ParentLink.Group"
local group, allSame, count = nil, true, 0
for _, t in pairs(comp:GetToolList(true)) do
  count = count + 1
  local g = t:GetData(KEY)
  if not g then
    allSame = false
  elseif group == nil then
    group = g
  elseif g ~= group then
    allSame = false
  end
end

if count == 0 then
  print("[Tether] Select some tools first.")
  return
end

local script = (allSame and group) and "Tether - Unlink Selected.lua" or "Tether - Link Selected.lua"
dofile(comp:MapPath("Scripts:Comp/" .. script))
