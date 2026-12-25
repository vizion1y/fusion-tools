-- Tether: Unlink Selected
-- Removes the selected tools from their link group. Nothing else about the tools changes.
-- A group left with a single tool is cleared too, since a group of one links nothing.

local KEY = "ParentLink.Group"   -- name from when this was called Parent Link, kept so saved links still work

-- Linked tools carry a comment line "Tether: Link 1, 7 nodes"; unlinked tools lose it and the rest of
-- the group gets its count updated. Any comment text you wrote yourself is kept.
-- (Same function in Tether - Link Selected.lua.)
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
local n = 0
local touched = {}
comp:StartUndo("Tether: Unlink")
for _, t in pairs(comp:GetToolList(true)) do
  local g = t:GetData(KEY)
  if g then touched[g] = true; t:SetData(KEY, nil); n = n + 1 end
end
-- Clear groups that now have only one member left.
local left = {}
for _, t in ipairs(comp:GetToolList(false)) do
  local g = t:GetData(KEY)
  if g and touched[g] then
    left[g] = left[g] or {}
    table.insert(left[g], t)
  end
end
for _, tools in pairs(left) do
  if #tools == 1 then tools[1]:SetData(KEY, nil) end
end
UpdateLinkComments(comp, KEY)
comp:EndUndo(true)
print(string.format("[Tether] Unlinked %d tools.", n))
