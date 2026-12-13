-- WeaponAnvil: the on-screen cards (the hint at the anvil and the slot machine reveal).
-- Copyright (C) 2026 AutoComput
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- The cards are the game's own pickup card widget (UI_Interact_C), created from Lua and
-- added to the viewport. The game uses the same class for its pickups, so the mod's
-- cards carry a marker text in their hidden LootPoolText and only marked cards are ever
-- removed. Every function here may throw; main.lua calls them under pcall.
--
-- Cached cards: the widgets are kept in `state` between ticks. A UE4SS object wrapper
-- holds a raw pointer, so once a card leaves the screen without this file removing it
-- and the game collects it, the address can hold another object: IsValid() is then true
-- but the methods are someone else's (seen live: "attempt to call a nil value (method
-- 'SetRenderOpacity')"). So every cached card is checked before use (getCardCondition):
-- still valid, still the same object (its full name, recorded at creation, matches: UE
-- does not reuse object names within a session), and still in the viewport. A card that
-- fails is dropped from `state` and never touched again, not even to remove it, and
-- counted for main.lua's log (cards.takeLostReport).
--
-- Layout is in viewport (slate) units: viewport pixels divided by the viewport scale.
-- A card is 540 x 142 units with a one-line description (measured live). All cards are
-- anchored at their centre; render transforms scale and move them around that centre.
local cards = {}

local widgetClassPath = "/Game/UI/Interact/UI_Interact.UI_Interact_C"
local widgetLibraryPath = "/Script/UMG.Default__WidgetBlueprintLibrary"
local layoutLibraryPath = "/Script/UMG.Default__WidgetLayoutLibrary"
local markerText = "WeaponAnvil card"

local cardWidth, cardHeight, cardGap = 540, 142, 24
-- The drawn part of a card (panel plus message line) is about 120 of its 142 units
-- (measured on screenshots); the drum spaces its rows by that.
local cardVisibleHeight = 120
local iconSize = 64
local zOrder = 50
-- Layout as shares of the viewport height. The reels are centred at 40% and may span
-- up to 68% of the height; the result card is centred low, above the HUD row (health at
-- the bottom left, weapon and ammo at the bottom right), where the hint card would be.
local reelCentreShare, reelMaxSpanShare = 0.40, 0.68
local resultCentreShare = 0.83
local hintTopShare = 0.72
-- The three reels fill the width but for these margins and gaps (slate units).
local sideMargin, reelGap = 20, 10

-- ESlateVisibility
local visible, collapsed, hidden = 0, 1, 2

local slotCount = 3

-- Widgets the mod created in this session. Checked with getCardCondition before every use.
local state = { hint = nil, reels = {}, result = nil, drum = { scale = 1, radius = 300 }, resultScale = 1 }
-- Icon path last put on each card, so the brush is only set when it changes.
local appliedIcons = setmetatable({}, { __mode = "k" })
-- Full name of each card this session created, by wrapper: the card's identity.
local cardNames = setmetatable({}, { __mode = "k" })
-- Cards found unusable since the last report, by condition ("offScreen", "replaced", "gone").
local lostCards = {}

local function isValidObject(object)
    return object ~= nil and object:IsValid()
end

-- "ok" when a cached card can be used. Otherwise "gone" (collected, or never ours),
-- "replaced" (the address holds another object now) or "offScreen" (still our card, but
-- something took it out of the viewport). Order matters: GetFullName exists on every
-- object, so it is asked before any widget method.
local function getCardCondition(widget)
    local name = cardNames[widget]
    if name == nil or not widget:IsValid() then return "gone" end
    if widget:GetFullName() ~= name then return "replaced" end
    if not widget:IsInViewport() then return "offScreen" end
    return "ok"
end

local function noteLost(condition)
    lostCards[condition] = (lostCards[condition] or 0) + 1
end

-- The card if it can be used, else nil (and counted as lost). The caller drops it from state.
local function checkCard(widget)
    if widget == nil then return nil end
    local condition = getCardCondition(widget)
    if condition == "ok" then return widget end
    noteLost(condition)
    return nil
end

-- state.hint or state.result if still usable; a lost one is dropped from state.
local function getStateCard(key)
    local card = checkCard(state[key])
    if card == nil then state[key] = nil end
    return card
end

-- A card of a reel if still usable; a lost one is dropped from the reel.
local function getReelCard(reel, position)
    local card = reel and checkCard(reel.cards[position])
    if reel and card == nil then reel.cards[position] = nil end
    return card
end

-- "2 offScreen, 1 replaced" for the cards lost since the last call, or nil when none.
function cards.takeLostReport()
    local parts = {}
    for _, condition in ipairs({ "offScreen", "replaced", "gone" }) do
        if lostCards[condition] then parts[#parts + 1] = string.format("%d %s", lostCards[condition], condition) end
    end
    lostCards = {}
    return #parts > 0 and table.concat(parts, ", ") or nil
end

local function setText(textBlock, text)
    if isValidObject(textBlock) and textBlock:GetText():ToString() ~= text then
        textBlock:SetText(FText(text))
    end
end

local function setVisibility(widget, visibility)
    if isValidObject(widget) and widget:GetVisibility() ~= visibility then widget:SetVisibility(visibility) end
end

local function isMarked(widget)
    local marker = widget.LootPoolText
    return isValidObject(marker) and marker:GetText():ToString() == markerText
end

-- Removes a card of this session from the screen. A card that is no longer ours is only
-- counted: calling RemoveFromParent on whatever now sits at its address could take one
-- of the game's widgets away.
local function removeWidget(widget)
    if checkCard(widget) then widget:RemoveFromParent() end
end

-- Viewport size in slate units, or 1920 x 1080 when it cannot be read.
local function getViewportSize(playerController)
    local layoutLibrary = StaticFindObject(layoutLibraryPath)
    if not isValidObject(layoutLibrary) then return 1920, 1080 end
    local size = layoutLibrary:GetViewportSize(playerController)
    local scale = layoutLibrary:GetViewportScale(playerController)
    if not (size and size.X > 0 and size.Y > 0) then return 1920, 1080 end
    if not (type(scale) == "number" and scale > 0) then scale = 1 end
    return size.X / scale, size.Y / scale
end

-- Creates a marked card, adds it to the screen centred on (x, y), scaled.
local function createCard(x, y, scale)
    local playerController = FindFirstOf("CrabPC")
    if not isValidObject(playerController) then error("no player controller") end
    local widgetLibrary = StaticFindObject(widgetLibraryPath)
    local widgetClass = StaticFindObject(widgetClassPath)
    if not isValidObject(widgetLibrary) or not isValidObject(widgetClass) then error("card widget class not loaded") end
    local card = widgetLibrary:Create(playerController, widgetClass, playerController)
    if not isValidObject(card) then error("the game refused to create a card") end
    -- Marked first, so a card is never left on screen unmarked.
    cardNames[card] = card:GetFullName()
    card.LootPoolText:SetText(FText(markerText))
    setVisibility(card.LootPoolText, hidden)
    for _, name in ipairs({ "CostHorizontalBox", "SalvageHorizontalBox" }) do
        setVisibility(card[name], collapsed)
    end
    -- The icon sits in a SizeBox. At 64 units a card with an icon is as tall as one
    -- without (142 units with a one-line description), so the row lines up.
    local iconBox = card.IconImage:GetParent()
    if isValidObject(iconBox) and iconBox:IsA("/Script/UMG.SizeBox") then
        iconBox:SetWidthOverride(iconSize)
        iconBox:SetHeightOverride(iconSize)
    end
    card:AddToViewport(zOrder)
    card:SetAlignmentInViewport({ X = 0.5, Y = 0.5 })
    card:SetPositionInViewport({ X = x, Y = y }, false)
    if scale ~= 1 then card:SetRenderScale({ X = scale, Y = scale }) end
    return card
end

-- face: { label, title, detail, iconPath } (see roll.lua). message: the line under the card.
local function applyFace(card, face, message)
    if not isValidObject(card) then return end
    setText(card.TypeText, face.label or "")
    setText(card.NameText, face.title or "")
    setText(card.DescriptionText, face.detail or "")
    setText(card.InteractMessageText, message)
    if appliedIcons[card] ~= (face.iconPath or false) then
        appliedIcons[card] = face.iconPath or false
        local texture = face.iconPath and StaticFindObject(face.iconPath) or nil
        if isValidObject(texture) then
            card.IconImage:SetBrushFromTexture(texture, false)
            setVisibility(card.IconImage, visible)
        else
            setVisibility(card.IconImage, collapsed)
        end
    end
end

local function hideKeyHint(card)
    setVisibility(card.InteractKeyText, collapsed)
    setVisibility(card.InteractControllerIcon, collapsed)
end

------------------------------------------------------------------------------
-- Hint card at the anvil
------------------------------------------------------------------------------

-- Shows the hint card (creating it when needed). Cheap when it is already up.
function cards.showHint(title, message, keyName)
    if getStateCard("hint") == nil then
        local width, height = getViewportSize(FindFirstOf("CrabPC"))
        state.hint = createCard(width / 2, height * hintTopShare + cardHeight / 2, 1)
        for _, name in ipairs({ "TypeText", "DescriptionText", "IconImage", "InteractControllerIcon" }) do
            setVisibility(state.hint[name], collapsed)
        end
    end
    setText(state.hint.NameText, title)
    setText(state.hint.InteractMessageText, message)
    setText(state.hint.InteractKeyText, keyName)
end

function cards.hideHint()
    if state.hint == nil then return end
    removeWidget(state.hint)
    state.hint = nil
end

------------------------------------------------------------------------------
-- Slot machine reels
------------------------------------------------------------------------------
-- The reveal has two phases of three reels each (see reveal.lua); each phase calls
-- showReels with its own kinds and faces. Each reel is a drum of cardsPerReel cards, all
-- placed on the same spot. main.lua gives
-- each card a row offset (0 = the centre row, negative = above, positive = below, up to
-- +-4 where the drum wraps). placeReelCard puts row offset r at angle r * rowAngle on
-- the drum: moved by drumRadius * sin(angle), squashed by cos(angle), narrowed and
-- dimmed towards the top and bottom. Seven rows are in sight; the eighth card is out
-- of sight, where it wraps from the bottom to the top and gets its next face.

cards.cardsPerReel = 8
-- Rows 24 degrees apart: seven in sight (0, +-24, +-48, +-72); the eighth card sits at
-- +-96, behind the drum and invisible, where it wraps. Neighbouring rows are rowGapShare
-- of a card height apart at the centre, so they nearly touch like the faces of a drum.
local rowAngle = 24
local rowGapShare = 0.03
-- Panel tint per reel kind (LinearColor for RarityBorder:SetBrushColor; kinds as in
-- roll.reelKinds). The centre row of a reel has the full colour; the other rows are
-- darker. Phase 1 is red, blue, orange; phase 2 teal, pink, green. Pink and teal stay
-- clear of the tier colours (grey, green, blue, purple, gold) that the POWER reel takes
-- when it stops.
local reelColors = {
    body = { R = 0.85, G = 0.2, B = 0.15, A = 1 },
    shot = { R = 0.15, G = 0.45, B = 1.0, A = 1 },
    speed = { R = 1.0, G = 0.5, B = 0.05, A = 1 },
    pattern = { R = 0.2, G = 0.75, B = 0.3, A = 1 },
    magazine = { R = 0.05, G = 0.7, B = 0.7, A = 1 },
    power = { R = 0.95, G = 0.3, B = 0.55, A = 1 },
}
-- Reels shown when showReels gets no kinds (the first three).
local defaultReelKinds = { "body", "shot", "speed" }
local offCentreShade = 0.45
-- Panel tint of the result card per power tier (see roll.lua).
local tierColors = {
    common = { R = 0.75, G = 0.75, B = 0.75, A = 1 },
    uncommon = { R = 0.25, G = 0.8, B = 0.3, A = 1 },
    rare = { R = 0.2, G = 0.5, B = 1.0, A = 1 },
    epic = { R = 0.65, G = 0.25, B = 0.95, A = 1 },
    legendary = { R = 1.0, G = 0.7, B = 0.1, A = 1 },
}

-- state.reels[reel] = { cards = { widget per drum position }, shown = { last transform per card },
--                       color = the reel's tint (its kind's colour, or the tier colour once a
--                       POWER reel stops) }
-- state.drum = { scale, radius }; state.reelFade = opacity factor while the reels fade out

-- Reel centres, the drum's centre height, the card scale and the drum radius, from the
-- viewport size (slate units). The scale fills the width; it is smaller only when the
-- drums would be taller than reelMaxSpanShare of the height.
local function getReelLayout()
    local width, height = getViewportSize(FindFirstOf("CrabPC"))
    local widthScale = (width - 2 * sideMargin - (slotCount - 1) * reelGap) / (slotCount * cardWidth)
    -- Drum height per unit of scale: centres of the outer rows plus their half heights.
    local halfStep = math.rad(rowAngle / 2)
    local outerAngle = math.rad(3 * rowAngle)
    local radiusPerScale = cardVisibleHeight * (1 + rowGapShare) / (2 * math.sin(halfStep))
    local spanPerScale = 2 * (radiusPerScale * math.sin(outerAngle) + cardVisibleHeight / 2 * math.cos(outerAngle))
    local scale = math.min(widthScale, height * reelMaxSpanShare / spanPerScale)
    local centres = {}
    for reelIndex = 1, slotCount do
        centres[reelIndex] = width / 2 + (reelIndex - 2) * (cardWidth * scale + reelGap)
    end
    return centres, height * reelCentreShare, scale, radiusPerScale * scale, width, height
end

local function shade(color, factor)
    return { R = color.R * factor, G = color.G * factor, B = color.B * factor, A = color.A }
end

local function tint(card, color)
    if isValidObject(card) and isValidObject(card.RarityBorder) then card.RarityBorder:SetBrushColor(color) end
end

-- Removes the reels, keeping the result card.
function cards.removeReels()
    for _, reel in pairs(state.reels) do
        for _, card in pairs(reel.cards) do removeWidget(card) end
    end
    state.reels = {}
end

function cards.removeSpinCards()
    cards.removeReels()
    removeWidget(state.result)
    state.result = nil
end

-- Fades the reels (1 = fully shown, 0 = gone); applied as placeReelCard places them.
function cards.setReelFade(fade)
    state.reelFade = fade
end

function cards.setResultOpacity(opacity)
    local card = getStateCard("result")
    if card then card:SetRenderOpacity(math.max(0, math.min(1, opacity))) end
end

-- Replaces any spin cards with three reels. reelFaces[reel][position] is the first face
-- of each card on each drum; reelKinds[reel] (roll.reelKinds names) picks each reel's
-- colour. All cards start invisible until placeReelCard places them.
function cards.showReels(reelFaces, reelKinds)
    cards.removeSpinCards()
    reelKinds = reelKinds or defaultReelKinds
    local centres, centreY, scale, radius = getReelLayout()
    state.drum = { scale = scale, radius = radius }
    state.reelFade = 1
    for reelIndex = 1, slotCount do
        local reel = { cards = {}, shown = {}, color = reelColors[reelKinds[reelIndex]] or reelColors.body }
        state.reels[reelIndex] = reel
        for position = 1, cards.cardsPerReel do
            local card = createCard(centres[reelIndex], centreY, 1)
            reel.cards[position] = card
            reel.shown[position] = {}
            hideKeyHint(card)
            applyFace(card, reelFaces[reelIndex][position], "")
            card:SetRenderOpacity(0)
        end
    end
end

-- Puts a face on one card of a reel. A card that is gone is skipped.
function cards.setReelFace(reelIndex, position, face, message)
    local card = getReelCard(state.reels[reelIndex], position)
    if card then applyFace(card, face, message) end
end

-- Places one card of a reel at a row offset on its drum, with an extra scale for the
-- lock pop. The card in the centre row gets the reel's full colour and centreMessage;
-- the others are darker with no message. Calls the game only when something changes.
function cards.placeReelCard(reelIndex, position, rowOffset, popScale, centreMessage)
    local reel = state.reels[reelIndex]
    local card = getReelCard(reel, position)
    if card == nil then return end
    local shown = reel.shown[position]
    local radians = math.rad(rowOffset * rowAngle)
    local facing = math.cos(radians)
    if facing <= 0.05 then
        if shown.opacity ~= 0 then
            card:SetRenderOpacity(0)
            shown.opacity = 0
        end
        return
    end
    local isCentre = math.abs(rowOffset) < 0.5
    if shown.isCentre ~= isCentre then
        tint(card, isCentre and reel.color or shade(reel.color, offCentreShade))
        setText(card.InteractMessageText, isCentre and centreMessage or "")
        shown.isCentre = isCentre
    end
    local drum = state.drum
    local pop = popScale or 1
    local opacity = math.floor((0.2 + 0.8 * facing ^ 3) * (state.reelFade or 1) * 100 + 0.5) / 100
    local offset = math.floor(drum.radius * math.sin(radians) + 0.5)
    local scaleX = math.floor(drum.scale * (0.7 + 0.3 * facing) * pop * 1000 + 0.5) / 1000
    local scaleY = math.floor(drum.scale * facing * pop * 1000 + 0.5) / 1000
    if shown.offset ~= offset then
        card:SetRenderTranslation({ X = 0, Y = offset })
        shown.offset = offset
    end
    if shown.scaleX ~= scaleX or shown.scaleY ~= scaleY then
        card:SetRenderScale({ X = scaleX, Y = scaleY })
        shown.scaleX, shown.scaleY = scaleX, scaleY
    end
    if shown.opacity ~= opacity then
        card:SetRenderOpacity(opacity)
        shown.opacity = opacity
    end
end

-- Shows a reel as locked: the face and message on the card in the centre row. A face
-- with a tier (the POWER reel) turns the reel to that tier's colour; placeReelCard
-- applies it on its next call.
function cards.lockReel(reelIndex, centrePosition, face, message)
    local reel = state.reels[reelIndex]
    if reel == nil then return end
    if face.tier and tierColors[face.tier] then
        reel.color = tierColors[face.tier]
        if reel.shown[centrePosition] then reel.shown[centrePosition].isCentre = nil end
    end
    local card = getReelCard(reel, centrePosition)
    if card then applyFace(card, face, message) end
end

-- Shows the finished weapon low on the screen, tinted by its tier.
function cards.showResult(face, message)
    removeWidget(state.result)
    local _, _, scale, _, width, height = getReelLayout()
    state.result = createCard(width / 2, height * resultCentreShare, scale)
    hideKeyHint(state.result)
    tint(state.result, tierColors[face.tier] or tierColors.common)
    applyFace(state.result, face, message)
    state.resultScale = scale
end

-- Scales the result card for its pop (1 = normal size).
function cards.popResult(popScale)
    local card = getStateCard("result")
    if card == nil then return end
    local scale = math.floor((state.resultScale or 1) * popScale * 1000 + 0.5) / 1000
    card:SetRenderScale({ X = scale, Y = scale })
end

-- Removes every card of this mod, also those an earlier session (before a mod reload)
-- left on screen. Unmarked cards belong to the game and are never touched.
function cards.removeAll()
    cards.hideHint()
    cards.removeSpinCards()
    local removedCount = 0
    for _, widget in ipairs(FindAllOf("UI_Interact_C") or {}) do
        if isValidObject(widget) and isMarked(widget) and widget:IsInViewport() then
            widget:RemoveFromParent()
            removedCount = removedCount + 1
        end
    end
    return removedCount
end

return cards
