--!nonstrict

-- Copyright (c) 2026 Corridon Capital
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- Window furniture: the collapsed "Show" face main wears while hidden (window.collapsed*
-- fields), plus the first-open new-user check. The welcome greeting itself is just a toast now.

local utility = script.Parent.Parent.utility
local variables = require(utility.variables)
local filesystem = require(utility.filesystem)
local constants = require(utility.constants)
local imageCache = require(utility.imageCache)
local pointer = require(utility.pointer)
local hapticEngine = require(utility.HapticEngine)

local chrome = {}

-- How far the cursor may travel before a press on the collapsed pill counts as a drag rather
-- than a click. Small enough that a deliberate tap always opens, big enough to survive a
-- shaky finger on a phone.
local dragThreshold = 5

-- The face main wears once collapsed: the Cattyware logo, centred inside a warm-black pill with a
-- peach rim. The pill body is a rounded overlay that fades in over main (main keeps its window
-- gradient underneath, so nothing has to be swapped back on Show). The logo comes from
-- assets/ via imageCache.brand; until it lands (or without file access) the old icon stands in.
local logoAspect = 640 / 309

function chrome.buildCollapsedFace(window)
    local iconOnly = window.showIconOnly
    local brand = constants.brand

    window.collapsedBody = window:Create("Frame", {
        Name = "CollapsedBody",
        BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 1, -- shown = 0, set by chrome.setCollapsedShown
        BorderSizePixel = 0,
        Size = UDim2.fromScale(1, 1),
        ZIndex = constants.zIndex.restoreContent - 1,

        Parent = window.main,
    })

    window:Create("UICorner", {
        CornerRadius = UDim.new(1, 0),
        Parent = window.collapsedBody,
    })

    window:Create("UIGradient", {
        Rotation = 90,
        Color = ColorSequence.new(brand.pillTop, brand.pillBottom),
        Parent = window.collapsedBody,
    })

    window.collapsedStroke = window:Create("UIStroke", {
        Color = brand.peach,
        Thickness = 1.5,
        Transparency = 1, -- shown = 0.35
        Parent = window.collapsedBody,
    })

    local logoHeight = if iconOnly then 20 else 30
    window.collapsedIcon = window:Create("ImageLabel", {
        Name = "CollapsedIcon",
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(math.round(logoHeight * logoAspect), logoHeight),
        BackgroundTransparency = 1,
        ScaleType = Enum.ScaleType.Fit,
        -- raw value: Create routes Image through image.resolve (concat would double the prefix)
        Image = window.showIcon,
        ZIndex = constants.zIndex.restoreContent,

        ImageTransparency = 1, -- shown = 0, set by chrome.setCollapsedShown

        Parent = window.main,
    })

    -- Swap the stand-in for the logo once it is cached. A raw uri is assigned straight to the
    -- label on purpose: image.resolve would blank it in secure mode.
    task.spawn(function()
        local ok, uri = pcall(imageCache.brand, brand.logoFile)
        if ok and uri and window.collapsedIcon and window.collapsedIcon.Parent then
            window.collapsedIcon.Image = uri
        end
    end)

    -- covers the whole window but only takes clicks while collapsed - Window:Hide/Show flip
    -- Visible as the morph starts/settles so it can never eat a click mid-animation or while
    -- the window is fully open. Active alone doesn't stop a GuiButton from still receiving
    -- clicks here, so Visible is what actually keeps it out of hit-testing.
    window.collapsedInteract = window:Create("TextButton", {
        Name = "CollapsedInteract",
        BackgroundTransparency = 1,
        Size = UDim2.fromScale(1, 1),
        Text = "",
        TextTransparency = 1,
        Visible = false,
        ZIndex = constants.zIndex.restoreInteract,

        Parent = window.main,
    })

    chrome.bindCollapsedDrag(window)
end

-- Drag the collapsed pill around. A press only counts as a click if the cursor barely moved -
-- past dragThreshold it was a drag, and the window stays shut.
function chrome.bindCollapsedDrag(window)
    local uis = variables.userInputService
    local dragging, moved = nil, false -- dragging is the InputObject that pressed it
    local grabOffset, grabMouse = Vector2.zero, Vector2.zero

    -- main.Position sits in a space shifted from AbsolutePosition by the gui inset, even though
    -- the ScreenGui ignores it - add it back or the pill jumps on the first move
    local function insetOffset()
        if window.screenGui and window.screenGui.IgnoreGuiInset then
            return variables.guiService:GetGuiInset()
        end
        return Vector2.zero
    end

    window:Connect(window.collapsedInteract.InputBegan, function(input, processed)
        if processed or not window.hidden or window.animating or pointer.held(dragging) then
            return
        end
        local inputType = input.UserInputType.Name
        if inputType ~= "MouseButton1" and inputType ~= "Touch" then
            return
        end

        dragging, moved = input, false
        grabMouse = pointer.position(input)
        grabOffset = window.main.AbsolutePosition + window.main.AbsoluteSize * window.main.AnchorPoint - grabMouse
    end)

    window:Connect(uis.InputEnded, function(input)
        if not dragging or not pointer.releases(dragging, input) then
            return
        end
        dragging = nil

        if moved then
            window._collapsedPosition = window.main.Position -- stay where it was put
            return
        end

        hapticEngine.click()
        window:ToggleHide()
    end)

    -- a release that never arrives (alt-tab with the button down) would otherwise leave the
    -- pill stuck to the cursor
    window:Connect(uis.WindowFocusReleased, function()
        dragging = nil
    end)

    window:Connect(variables.runService.RenderStepped, function()
        if not dragging then
            return
        end
        if not window.hidden or window.animating then
            dragging = nil -- the grab went stale under us
            return
        end

        local mouse = pointer.position(dragging)
        if not moved and (mouse - grabMouse).Magnitude < dragThreshold then
            return -- still inside the slop: it might yet be a click
        end
        moved = true

        local target = mouse + grabOffset + insetOffset()
        window.main.Position = UDim2.fromOffset(target.X, target.Y)
    end)
end

function chrome.isNewUser()
    local localPlayer = variables.localPlayer
    if not localPlayer then
        return false
    end

    -- No filesystem available - just show the banner every launch.
    if typeof(filesystem.isfile) ~= "function" or typeof(filesystem.writefile) ~= "function" then
        return true
    end

    local path = variables.fileSystemManager:getPath("lastuser.txt")
    local currentId = tostring(localPlayer.UserId)
    local isNew = true

    pcall(function()
        if filesystem.isfile(path) then
            isNew = filesystem.readfile(path) ~= currentId
        end
    end)

    pcall(function()
        filesystem.writefile(path, currentId)
    end)

    return isNew
end

-- Fade the collapsed face (pill body, rim and logo) in or out as main morphs into/out of the pill.
-- When tweenInfo is nil the values snap instantly.
function chrome.setCollapsedShown(window, shown, tweenInfo)
    local targets = {
        [window.collapsedIcon] = { ImageTransparency = if shown then 0 else 1 },
        [window.collapsedBody] = { BackgroundTransparency = if shown then 0 else 1 },
        [window.collapsedStroke] = { Transparency = if shown then 0.35 else 1 },
    }

    for instance, props in targets do
        if tweenInfo then
            variables.tweenService:Create(instance, tweenInfo, props):Play()
        else
            for property, value in props do
                instance[property] = value
            end
        end
    end
end

return chrome
