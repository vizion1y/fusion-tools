-- Tether: Clear All Links
-- From the Scripts menu: removes every Tether group in the current comp, plus the
-- "Tether: <group>, N nodes" comment lines. Your own comment text is kept. Undoable (Ctrl+Z / Cmd+Z).
-- The Console shortcut tetherclear() (Fusion/Scripts/tether.scriptlib) loads this file with TETHER_LOAD set
-- and calls run(fu, comp, scope, countOnly):
--   scope nil / "comp" : every link in the current comp
--   scope "selected"   : only the selected nodes (a group left with one node is cleared too)
--   scope "project"    : every Fusion comp on every timeline of the open project ("all" works too)
--   countOnly true     : change nothing, only report what would be cleared
-- Each comp gets its own undo step. Plain Lua, works the same on Windows, Mac and Linux.
local KEY = "ParentLink.Group"   -- name from when this was called Parent Link, kept so saved links still work
-- the comment line, also with the old name
local function isMark(line) return line:match("^Tether: .-, %d+ nodes$") or line:match("^Parent Link: .-, %d+ nodes$") end

-- Rewrites the Tether comment line on every tool of a comp to match its current group (none = removed).
local function updateComments(comp)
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

-- Clears links in one comp. onlySelected: just the selected tools. Returns the number of tools unlinked.
local function clearComp(comp, onlySelected, countOnly)
  local targets = {}
  if onlySelected then
    for _, t in pairs(comp:GetToolList(true)) do if t:GetData(KEY) then table.insert(targets, t) end end
  else
    for _, t in ipairs(comp:GetToolList(false)) do if t:GetData(KEY) then table.insert(targets, t) end end
  end
  local hasMark = false
  if not onlySelected then
    for _, t in ipairs(comp:GetToolList(false)) do
      local c = t:GetInput("Comments")
      if c and (c:match("Tether: .-, %d+ nodes") or c:match("Parent Link: .-, %d+ nodes")) then hasMark = true; break end
    end
  end
  if countOnly or (#targets == 0 and not hasMark) then return #targets end

  comp:StartUndo(onlySelected and "Tether: Unlink Selected" or "Tether: Clear All Links")
  local touched = {}
  for _, t in ipairs(targets) do touched[t:GetData(KEY)] = true; t:SetData(KEY, nil) end
  if onlySelected then
    -- a group left with a single tool links nothing: clear it too
    local left = {}
    for _, t in ipairs(comp:GetToolList(false)) do
      local g = t:GetData(KEY)
      if g and touched[g] then left[g] = left[g] or {}; table.insert(left[g], t) end
    end
    for _, tools in pairs(left) do if #tools == 1 then tools[1]:SetData(KEY, nil) end end
  end
  updateComments(comp)
  comp:EndUndo(true)
  return #targets
end

-- Every Fusion comp on every timeline of the open project (doesn't switch timeline or project).
local function projectComps()
  local comps = {}
  local resolve = bmd.scriptapp("Resolve")
  local project = resolve and resolve:GetProjectManager():GetCurrentProject()
  if not project then return comps end
  for ti = 1, project:GetTimelineCount() do
    local tl = project:GetTimelineByIndex(ti)
    if tl then
      for tr = 1, tl:GetTrackCount("video") do
        for _, item in ipairs(tl:GetItemListInTrack("video", tr) or {}) do   -- ipairs: the list also has a "__flags" key
          local n = item:GetFusionCompCount() or 0
          for ci = 1, n do
            local c = item:GetFusionCompByIndex(ci)
            if c then
              table.insert(comps, { comp = c, where = tl:GetName() .. " / " .. item:GetName() .. (n > 1 and (" comp " .. ci) or "") })
            end
          end
        end
      end
    end
  end
  return comps
end

-- Tether no longer has Combine on: forget it, and on Windows tell the click helper (it stops sending the
-- Ctrl/Shift+click check).
local function released(fu)
  fu:SetData("Tether.CombineOwned", nil)
  pcall(function()
    local ffi = require("ffi")
    if ffi.os ~= "Windows" then return end
    pcall(ffi.cdef, "void *OpenEventA(uint32_t access, int inherit, const char *name);")
    pcall(ffi.cdef, "int ResetEvent(void *h);")
    pcall(ffi.cdef, "int CloseHandle(void *h);")
    local h = ffi.C.OpenEventA(0x0002, 0, "Local\\TetherCombineOwned")
    if h ~= nil then ffi.C.ResetEvent(h); ffi.C.CloseHandle(h) end
  end)
end

local function run(fu, comp, scope, countOnly)
  scope = scope and tostring(scope):lower() or "comp"
  local verb = countOnly and "Would clear" or "Cleared"
  if scope == "project" or scope == "all" then
    local total, used = 0, 0
    for _, e in ipairs(projectComps()) do
      local n = clearComp(e.comp, false, countOnly)
      if n > 0 then
        used = used + 1
        print(string.format("[Tether]   %s: %d tools", e.where, n))
      end
      total = total + n
    end
    if not countOnly then released(fu) end
    print(string.format("[Tether] %s %d linked tools in %d comp%s of this project.", verb, total, used, used == 1 and "" or "s"))
    return total
  end
  if not comp then print("[Tether] No comp open."); return 0 end
  if scope == "selected" or scope == "sel" then
    local n = clearComp(comp, true, countOnly)
    print(string.format("[Tether] %s links on %d selected tools.", verb, n))
    return n
  end
  if scope ~= "comp" then
    print('[Tether] tetherclear() = this comp, tetherclear("selected") = selected nodes, tetherclear("project") = every comp in this project.')
    return 0
  end
  local n = clearComp(comp, false, countOnly)
  if not countOnly then released(fu) end
  print(string.format("[Tether] %s all links in this comp (%d tools).", verb, n))
  return n
end

if TETHER_LOAD then return run end
run(fu, comp, "comp")