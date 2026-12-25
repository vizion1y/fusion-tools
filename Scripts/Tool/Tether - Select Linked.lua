-- Tether: Select Linked (node right-click > Script menu)
-- Runs the comp script with `tool` set to the node you right-clicked.
local path = comp:MapPath("Scripts:Comp/Tether - Select Linked.lua")
local chunk, err = loadfile(path)
if not chunk then
  print("[Tether] Can't load " .. tostring(path) .. ": " .. tostring(err))
  return
end
chunk()
