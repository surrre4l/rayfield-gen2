#!/usr/bin/env python3
"""Builds demo/cattyware-demo.luau: the whole src/ tree plus a small demo window, in one file.

Run it with `python3 scripts/build-demo.py`, then load the result in an executor:
    loadstring(game:HttpGet("https://raw.githubusercontent.com/surrre4l/rayfield-gen2/main/demo/cattyware-demo.luau"))()

The sources ride along as long strings and are loaded through a tiny fake instance tree, so the
modules' script.Parent.x / script.utility.x requires resolve exactly as they do under Rojo.
"""
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "src")
OUT = os.path.join(ROOT, "demo", "cattyware-demo.luau")

files = {}
for base, _, names in os.walk(SRC):
    for name in sorted(names):
        if not name.endswith(".luau"):
            continue
        full = os.path.join(base, name)
        rel = os.path.relpath(full, SRC)[:-5].replace(os.sep, "/")
        with open(full, encoding="utf-8") as fh:
            files[rel] = fh.read()

level = 1
while any(re.search(r"\]" + "=" * level + r"\]", s) for s in files.values()):
    level += 1
eq = "=" * level

prelude = r'''
-- Cattyware pill demo: Rayfield Gen2 fork, built by scripts/build-demo.py. Do not edit by hand.
local baseEnv = getfenv()

local Node = {}
Node.__index = function(self, key)
    local d = rawget(self, "_d")
    if key == "Parent" then return d.parent end
    if key == "Name" then return d.name end
    local child = d.children[key]
    if child then return child end
    if key == "GetAttribute" then return function() return nil end end
    if key == "FindFirstChild" then return function(_, n) return d.children[n] end end
    return nil
end

local function newNode(name, parent)
    local node = setmetatable({ _d = { name = name, parent = parent, children = {} } }, Node)
    if parent then rawget(parent, "_d").children[name] = node end
    return node
end

local root = newNode("Rayfield", nil)
local cache = {}

local function realRequire(target)
    if type(target) == "table" and getmetatable(target) == Node then
        local d = rawget(target, "_d")
        if cache[target] ~= nil then return cache[target] end
        if not d.source then error("cattyware demo: " .. d.name .. " is a folder, not a module") end
        local fn, err = loadstring(d.source, "=" .. d.path)
        if not fn then error(err) end
        local env = setmetatable({ script = target, require = realRequire }, { __index = baseEnv })
        setfenv(fn, env)
        local result = fn()
        cache[target] = result == nil and true or result
        return cache[target]
    end
    return require(target)
end

local function mount(path, source)
    local node = root
    if path ~= "init" then
        for part in string.gmatch(path, "[^/]+") do
            node = rawget(node, "_d").children[part] or newNode(part, node)
        end
    end
    local d = rawget(node, "_d")
    d.source, d.path = source, "Rayfield/" .. path
end
'''

demo = r'''
local Rayfield = realRequire(root)

local window = Rayfield:CreateWindow({
    name = "Cattyware",
    subtitle = "Pill demo",
    configuration = { autoSave = false, autoLoad = false },
})

local home = window:CreateTab({ name = "Home", icon = "lucide:house" })
home:CreateSection({ name = "Collapsed pill" })
home:CreateButton({
    name = "Collapse to pill now",
    callback = function()
        window:Hide()
    end,
})
home:CreateToggle({ name = "Meow", value = true })

-- show the pill without anyone having to find the button: the window folds up after a few seconds,
-- click the pill to bring it back (press K to toggle too)
task.delay(5, function()
    if not window.unloaded then
        window:Hide()
    end
end)

return Rayfield
'''

parts = [prelude]
for rel in sorted(files, key=lambda r: (r != "init", r)):
    parts.append('mount(%r, [%s[%s]%s])' % (rel, eq, files[rel], eq))
parts.append(demo)

os.makedirs(os.path.dirname(OUT), exist_ok=True)
with open(OUT, "w", encoding="utf-8") as fh:
    fh.write("\n".join(parts))
print("wrote", OUT, os.path.getsize(OUT), "bytes,", len(files), "modules, bracket level", level)
