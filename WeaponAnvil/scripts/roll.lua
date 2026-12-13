-- WeaponAnvil: builds the recipe for a random weapon, and the texts that describe it.
-- Copyright (C) 2026 AutoComput
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- Pure Lua: no game calls, so it can be read and tested on its own. main.lua collects
-- the pools from the game, calls roll.createRecipe, and turns the recipe into a weapon.
-- The "faces" here are the plain texts the slot machine cards show (see cards.lua).
--
-- Balance: a power model (see "Power model" below) turns a weapon into modelled damage
-- per second. The stock weapons, run through the same model, give the baseline (their
-- medians). A recipe rolls a target power within a band around that baseline and solves
-- the fire rate, magazine and reload to hit it, so a forged weapon is neither a toy nor
-- a screen-clearer, whatever parts it was given.
local roll = {}

-- ECrabFormationType runs from 0 (Single) to 24 (LargeRing). 25 is "Random", which is
-- left out because nobody has tested what a weapon does with it (and the power model
-- would need its projectile count).
local lastFormationType = 24
local automaticFireMode, burstFireMode = 0, 1

-- Words for ECrabFormationType 0..24 (enum names confirmed live).
local formationNames = {
    [0] = "Single", "Double", "Triple", "Quad",
    "Small Cluster", "Medium Cluster", "Large Cluster",
    "Small Arc", "Tight Small Arc", "Tight Medium Arc", "Large Arc", "Tight Large Arc", "Triple Arc",
    "Box", "Triangle", "X", "Square", "Large Square", "Circle", "Large Circle",
    "Line", "Cross", "Ring", "Medium Ring", "Large Ring",
}

-- Projectiles per shot for ECrabFormationType 0..24. No data file holds these (the game
-- builds formations in native code), so they come from the enum names and from the stock
-- weapons that use them. Single to Quad follow from their names; every entry marked "?"
-- is a guess still to be counted live. Stock users: Auto Shotgun and Cluster Launcher
-- MediumCluster, Popcorn Shotgun MediumArcTightSpread, Crossbow LargeArc, Lightning
-- Scepter SmallArc, Marksman Rifle Triple.
local formationProjectileCounts = {
    [0] = 1, -- Single
    2,       -- Double
    3,       -- Triple
    4,       -- Quad
    3,       -- SmallCluster ?
    5,       -- MediumCluster ? (Auto Shotgun, Cluster Launcher)
    8,       -- LargeCluster ?
    3,       -- SmallArc ? (Lightning Scepter)
    3,       -- SmallArcTightSpread ?
    5,       -- MediumArcTightSpread ? (Popcorn Shotgun)
    5,       -- LargeArc ? (Crossbow)
    7,       -- LargeArcTightSpread ?
    9,       -- TripleArc ? (three arcs of three)
    4,       -- Box ?
    3,       -- Triangle ?
    5,       -- X ? (a centre and four arms)
    8,       -- Square ? (corners and edge middles)
    12,      -- LargeSquare ?
    8,       -- Circle ?
    12,      -- LargeCircle ?
    3,       -- Line ?
    5,       -- Cross ?
    8,       -- Ring ?
    12,      -- MediumRing ?
    16,      -- LargeRing ?
}

-- The HUD weapon name has room for about 16.5 capital A's (measured live); W and M are
-- about a third wider, a space about a third of an A. Names stay within this budget
-- (with a margin) and never pass 18 characters.
local maxWeaponNameLength = 18
local maxWeaponNameWidth = 15.5
local letterWidths = { M = 1.35, W = 1.35, I = 0.5, J = 0.8, [" "] = 0.35, ["1"] = 0.6 }

-- Words of a projectile name that say nothing on their own, so a weapon name never
-- uses them: "Tornado Shot" gives "Tornado Rifle", not "Shot Rifle". Taken from the
-- projectile asset names (LaserCrab_Weapon, LightningCrab_Single, Scorpion_Heavy,
-- EliteHornet_EpicCircle, BossAnt_HomingShape, EliteIceSkull_DelayedHoming, FireAnt_Arc...).
-- Numbers and single letters (BossAnt_X) count as filler too, see isFillerWord.
local fillerWords = {
    Shot = true, Shots = true, Weapon = true, Single = true, Projectile = true, Heavy = true,
    Arc = true, Fan = true, Circle = true, Epic = true, Shape = true, Homing = true, Delayed = true,
}
-- Used instead of a projectile word when every combination would give a stock weapon's
-- name (an "Auto Rifle" shot on the Auto Rifle body), tried in this order.
local fallbackPrefixes = { "Forged", "Anvil" }

-- A stat whose highest stock value is this many times its lowest is rolled on a
-- logarithmic scale. Otherwise most rolls of, say, fire rate (0.6 to 25) would be fast.
local logScaleRatio = 10

-- Weights for the weighted picks of body, projectile and formation, so a new roll feels
-- new. The part the player holds now never rolls again (unless it is the only choice);
-- a part from the last few forges rolls at a tenth of the normal rate.
local currentItemWeight = 0
local recentItemWeight = 0.1
local normalItemWeight = 1
-- How many forges back a part counts as recent.
roll.historyLength = 3

-- How often each size of formation rolls. The patterns are the fun part, so big ones are
-- not rare: each size group gets this share of the forges, split evenly among the
-- formations in it (by roll.getProjectileCount), so every formation can roll. A group's
-- share is a base weight; the no-repeat weights above multiply it.
local formationSizeGroups = {
    { name = "1-3", maxCount = 3, share = 0.38 },
    { name = "4-7", maxCount = 7, share = 0.35 },
    { name = "8+", maxCount = math.huge, share = 0.27 },
}

local function pickRandom(list)
    return list[math.random(#list)]
end

local function containsValue(list, value)
    for _, entry in ipairs(list or {}) do
        if entry == value then return true end
    end
    return false
end

function roll.getHistoryWeight(key, currentKey, recentKeys)
    if currentKey ~= nil and key == currentKey then return currentItemWeight end
    if containsValue(recentKeys, key) then return recentItemWeight end
    return normalItemWeight
end

-- Picks one item of a non-empty list, weighted as above. getKey(item) gives the value
-- compared with currentKey (or nil) and recentKeys (a list, or nil). getBaseWeight(item)
-- (optional) multiplies each weight, such as the formation size weights. When every weight
-- is 0 (the list holds only the current item) the pick is uniform, so it never fails.
function roll.pickWeighted(items, getKey, currentKey, recentKeys, getBaseWeight)
    local weights, totalWeight = {}, 0
    for index, item in ipairs(items) do
        weights[index] = roll.getHistoryWeight(getKey(item), currentKey, recentKeys)
            * (getBaseWeight and getBaseWeight(item) or 1)
        totalWeight = totalWeight + weights[index]
    end
    if totalWeight <= 0 then return pickRandom(items) end
    local target = math.random() * totalWeight
    for index, item in ipairs(items) do
        target = target - weights[index]
        if target < 0 then return item end
    end
    -- Rounding can leave a tiny rest: the last item with a weight takes it.
    for index = #items, 1, -1 do
        if weights[index] > 0 then return items[index] end
    end
end

-- A fresh history of forged parts: plain lists of keys, newest last.
function roll.createHistory()
    return { bodies = {}, projectiles = {}, formations = {} }
end

local function pushRecent(list, value)
    list[#list + 1] = value
    while #list > roll.historyLength do table.remove(list, 1) end
end

-- Notes a recipe's parts in the history. Call it only when the weapon was equipped.
function roll.addToHistory(history, recipe)
    pushRecent(history.bodies, recipe.bodyName)
    pushRecent(history.projectiles, recipe.projectileKey)
    pushRecent(history.formations, recipe.formationType)
end

local function rollInRange(range)
    if range.isInteger then
        return math.random(math.floor(range.min), math.floor(range.max))
    end
    if range.max <= range.min then return range.min end
    if range.min > 0 and range.max / range.min >= logScaleRatio then
        return math.exp(math.log(range.min) + math.random() * (math.log(range.max) - math.log(range.min)))
    end
    return range.min + math.random() * (range.max - range.min)
end

-- "EliteBarrelSkull_Bomb" becomes "Elite Barrel Skull Bomb".
local function splitIntoWords(assetWord)
    local spaced = assetWord:gsub("_", " "):gsub("(%l)(%u)", "%1 %2")
    return spaced
end

local function getWords(text)
    local words = {}
    for word in text:gmatch("%S+") do words[#words + 1] = word end
    return words
end

-- "DA_Projectile_PoisonSkull_PiercingWave" becomes "Poison Skull Piercing Wave".
function roll.getProjectileWords(projectileShortName)
    return splitIntoWords((projectileShortName:gsub("^DA_Projectile_", "")))
end

-- Number without needless decimals: 150, 7.5, 0.53 -> "150", "7.5", "0.5".
local function formatNumber(value)
    if value >= 10 then return string.format("%d", math.floor(value + 0.5)) end
    local text = string.format("%.1f", value)
    return (text:gsub("%.0$", ""))
end

function roll.getFormationName(formationType)
    return formationNames[formationType] or ("Formation " .. tostring(formationType))
end

-- ECrabFireMode has only Automatic and Burst, so there is no "Semi" to show.
function roll.getFireModeText(fireMode, shotsPerBurst)
    if fireMode == burstFireMode then return string.format("Burst x%d", shotsPerBurst or 1) end
    return "Auto"
end

-- Estimated HUD width of a name, in widths of a capital A (the HUD shows capitals).
local function getDisplayWidth(text)
    local width = 0
    for character in text:upper():gmatch(".") do width = width + (letterWidths[character] or 1) end
    return width
end

local function fitsHud(text)
    return #text <= maxWeaponNameLength and getDisplayWidth(text) <= maxWeaponNameWidth
end

local function isFillerWord(word)
    return fillerWords[word] == true or word:match("^%d+$") ~= nil or #word <= 1
end

-- Lower case last words of the stock names ("rifle", "launcher", "staff"): the kind of
-- weapon. Projectiles named after a weapon ("Rocket Launcher") would otherwise give
-- names such as "Launcher Rifle"; "Rocket Rifle" says more.
local function getWeaponKindWords(stockNames)
    local kindWords = {}
    for name in pairs(stockNames or {}) do
        local nameWords = getWords(name)
        if #nameWords > 0 then kindWords[nameWords[#nameWords]] = true end
    end
    return kindWords
end

-- The projectile words a name may use, best first: from the last word to the first,
-- without filler words and without words the body name has already ("Rifle Auto Rifle").
-- Weapon kind words come after all others, so they are used only when nothing else is
-- left ("Crossbow" alone).
local function getNameWords(projectileWords, bodyWords, kindWords)
    local isBodyWord = {}
    for _, word in ipairs(bodyWords) do isBodyWord[word:lower()] = true end
    local words, laterWords, isTaken = {}, {}, {}
    local projectileWordList = getWords(projectileWords)
    for index = #projectileWordList, 1, -1 do
        local word = projectileWordList[index]
        local key = word:lower()
        if not isFillerWord(word) and not isBodyWord[key] and not isTaken[key] then
            local list = kindWords[key] and laterWords or words
            list[#list + 1] = word
            isTaken[key] = true
        end
    end
    for _, word in ipairs(laterWords) do words[#words + 1] = word end
    return words
end

-- The HUD shows capitals, so names are compared without case.
local function isStockName(name, stockNames)
    return stockNames ~= nil and stockNames[name:lower()] == true
end

-- "Triangle Crossbow" becomes "Triangle Crossb.": shortened until it fits with the period.
local function abbreviate(name)
    while #name > 1 and not fitsHud(name .. ".") do name = name:sub(1, -2) end
    return (name:gsub("%s+$", "")) .. "."
end

-- Returns the first of "<word> <body>" and "<word> <body's last word>" that fits the HUD
-- and is no stock weapon's name, or nil. Also returns whether either one fit at all.
local function findFittingName(word, bodyDisplayName, bodyLastWord, stockNames)
    local anyFits = false
    for _, candidate in ipairs({ word .. " " .. bodyDisplayName, word .. " " .. bodyLastWord }) do
        if fitsHud(candidate) then
            anyFits = true
            if not isStockName(candidate, stockNames) then return candidate, true end
        end
    end
    return nil, anyFits
end

-- A weapon name that fits the HUD: the projectile's last real word and the body name,
-- such as "Grub Auto Rifle", or "Grub Rifle" when that is too long. Still too long, the
-- last word is shortened and ends in a period ("Triangle Crossb."), so it reads as an
-- abbreviation rather than as text running off the screen. The cards show the full names.
-- stockNames (optional): set of lower case stock weapon names. A forged weapon never gets
-- one, so it cannot be mistaken for the stock weapon: on a clash an earlier projectile
-- word is tried, then a prefix such as "Forged".
function roll.buildWeaponName(projectileWords, bodyDisplayName, stockNames)
    local bodyWords = getWords(bodyDisplayName)
    local bodyLastWord = bodyWords[#bodyWords] or bodyDisplayName
    local nameWords = getNameWords(projectileWords, bodyWords, getWeaponKindWords(stockNames))

    for index, word in ipairs(nameWords) do
        local name, anyFits = findFittingName(word, bodyDisplayName, bodyLastWord, stockNames)
        if name then return name end
        -- The best word is only too wide: abbreviate it, as names always were. An abbreviation
        -- ends in a period, so it never equals a stock name.
        if index == 1 and not anyFits then return abbreviate(word .. " " .. bodyLastWord) end
    end
    for _, prefix in ipairs(fallbackPrefixes) do
        local name = findFittingName(prefix, bodyDisplayName, bodyLastWord, stockNames)
        if name then return name end
    end
    return abbreviate(fallbackPrefixes[1] .. " " .. bodyLastWord)
end

------------------------------------------------------------------------------
-- Power model
------------------------------------------------------------------------------
-- A weapon's power is its modelled damage per second. Hit damage is the projectile's
-- ExplosionDamage (the hit damage in this game), raised by an effectiveness multiplier
-- for what raw damage misses (see effectivenessFactors), times the projectiles per shot
-- of the formation, times shots per second. From that:
--   burst DPS      = damage per shot x shots per second (while the trigger is held)
--   sustained DPS  = damage per magazine / (seconds to empty it + reload duration)
--   magazine damage = damage per shot x clip size
-- Power is sustained DPS as a multiple of the stock weapons' median. Mods, elements,
-- crits and enemy health are left out: the model only has to rank weapons, not predict
-- numbers on screen.

-- Effectiveness multiplier factors. Each one is clamped, so no single trait can make a
-- weapon run away; their product is clamped again by maxEffectiveness.
local effectivenessFactors = {
    -- An explosion hits everything in its radius. In a crowd, count one more enemy hit per
    -- areaRadiusPerExtraTarget world units of radius, at most maxAreaBonus more. The stock
    -- radii run from 10 (Auto Shotgun) to 1500 (Rocket Launcher, Arcane Wand).
    areaRadiusPerExtraTarget = 600,
    maxAreaBonus = 2,
    -- Proximity damage hurts enemies near the projectile along its whole flight (Blade
    -- Launcher, Lightning Scepter, the tornado and blade shots). Same idea as the radius,
    -- scaled by ProximityDamageMultiplier.
    proximityRadiusPerExtraTarget = 500,
    maxProximityBonus = 1.5,
    -- Each pierce or bounce can reach one more enemy, but often meets none: counted as a
    -- part of a hit, and only the first few (99 means unlimited).
    pierceBonusEach = 0.25,
    maxCountedPierces = 4,
    bounceBonusEach = 0.2,
    maxCountedBounces = 3,
    -- Homing shots miss less.
    homingMultiplier = 1.25,
    -- A damage area left behind (a poison cloud, burning ground) keeps hurting everything
    -- in the blast for a while: worth this many extra blasts, times its spawn chance. It is
    -- added beside the clamped multiplier, not inside it, because it is damage over time
    -- on top of the hit (the Poison Cannon is mostly its cloud).
    damageAreaBonus = 3,
    -- Child projectiles spawned by the explosion (popcorn from a kernel) add their own
    -- damage, with their own radius, but scatter, so only childHitShare of it counts.
    childHitShare = 0.5,
    maxCountedChildren = 8,
    maxEffectiveness = 6,
}

-- Tiers for the result card's colour, from the position of a weapon's power within the
-- band (0 = band minimum, 1 = band maximum): five equal parts. Below the band is common,
-- above it legendary.
local tierSteps = {
    { limit = 0.2, tier = "common" },
    { limit = 0.4, tier = "uncommon" },
    { limit = 0.6, tier = "rare" },
    { limit = 0.8, tier = "epic" },
}

-- Defaults of config.lua's powerBand, used when the pools carry none.
roll.defaultPowerBand = { min = 0.7, max = 1.3 }
-- The roll keeps the clip short: seconds of continuous fire per magazine within this part
-- (percentiles) of the stock weapons' own spread, so the Minigun's 8 s does not set the norm.
local magazineSecondsLowPercentile, magazineSecondsHighPercentile = 0.2, 0.8
-- Damage per magazine never passes this multiple of the stock median.
local magazineDamageCapMultiplier = 1.5
-- Reload duration: this share of its position in the stock range is random, the rest
-- follows the magazine damage (a bigger magazine reloads longer).
local reloadRandomShare = 0.6
-- Magazine floor: at least minClipShots shots and minMagazineSeconds of continuous fire,
-- unless the stock body's own clip is smaller. The floor wins over the magazine damage
-- cap: the cap is relaxed only as far as the floor needs.
local minClipShots = 4
local minMagazineSeconds = 2.5
-- Fire rate style: each forge rolls a preferred rate (shots per second) evenly on a log
-- scale between these multiples of its body's stock rate (within the stock range), so a
-- Minigun body stays fast and a Sniper body slow-ish, and rates spread instead of piling
-- up at the minimum. The rate is a soft goal: the parts are picked to reach the power
-- target near it, and a recipe outside the window tries other parts.
local bodyFireRateLowFactor, bodyFireRateHighFactor = 0.4, 2.5
-- Projectile picks favour a modelled hit damage near the damage per shot the preferred
-- rate needs, divided by the formation's projectile count (so big patterns get light
-- projectiles and single shots heavy ones): a log-normal weight with this spread (0.7 is
-- about a factor of two), times the no-repeat weight. Every projectile keeps a weight.
local projectileFitSpread = 0.7
local minProjectileFitWeight = 1e-4
-- The solver refines fire rate, clip and reload this many times (they depend on each other).
local solverPasses = 4
-- A recipe that misses re-picks parts, at most this many tries in total. The projectile is
-- re-picked first; the formation only changes after maxProjectileRepicks projectile tries,
-- and only when the weapon is still outside the band (the pattern is kept otherwise).
local maxBalanceAttempts = 12
local maxProjectileRepicks = 8
-- A recipe inside the band but further than this from its own target (as a log ratio,
-- 0.15 is about 16%) also tries other parts. Heavy projectiles held at the slowest fire
-- rate would otherwise all land at the top of the band, and most weapons would be gold.
local targetTolerance = 0.15
-- How much being outside the fire rate window counts against a recipe (per log unit),
-- next to missing the target (1 per log unit) and leaving the band (100 per log unit).
local rateWindowWeight = 0.5

local function clamp(value, low, high)
    return math.max(low, math.min(high, value))
end

function roll.getProjectileCount(formationType)
    return formationProjectileCounts[formationType] or 1
end

local function getAreaMultiplier(radius)
    local factors = effectivenessFactors
    return 1 + clamp((radius or 0) / factors.areaRadiusPerExtraTarget, 0, factors.maxAreaBonus)
end

-- The effectiveness multiplier of a projectile (pools.projectiles entry), without children.
function roll.getEffectiveness(projectile)
    local factors = effectivenessFactors
    local multiplier = getAreaMultiplier(projectile.explosionRadius)
    local proximityReach = (projectile.proximityRadius or 0) * (projectile.proximityMultiplier or 1)
    multiplier = multiplier * (1 + clamp(proximityReach / factors.proximityRadiusPerExtraTarget, 0, factors.maxProximityBonus))
    multiplier = multiplier * (1 + factors.pierceBonusEach * clamp(projectile.maxPiercings or 0, 0, factors.maxCountedPierces))
    multiplier = multiplier * (1 + factors.bounceBonusEach * clamp(projectile.maxBounces or 0, 0, factors.maxCountedBounces))
    if (projectile.homingScale or 0) > 0 then multiplier = multiplier * factors.homingMultiplier end
    return clamp(multiplier, 1, factors.maxEffectiveness)
end

-- Modelled damage of one projectile hit: its own damage times its effectiveness, plus
-- its lingering damage area, plus the share of its child projectiles' damage that counts.
function roll.getEffectiveHitDamage(projectile)
    local factors = effectivenessFactors
    local damage = projectile.damage or 0
    local ownDamage = damage * roll.getEffectiveness(projectile)
    local areaDamage = damage * factors.damageAreaBonus * clamp(projectile.damageAreaChance or 0, 0, 1)
        * getAreaMultiplier(projectile.explosionRadius)
    local childCount = clamp(projectile.childCount or 0, 0, factors.maxCountedChildren)
    local childDamage = childCount * (projectile.childDamage or 0) * getAreaMultiplier(projectile.childExplosionRadius)
    return ownDamage + areaDamage + factors.childHitShare * childDamage
end

-- Seconds a burst takes from its first to its last shot start; a new burst can only
-- start after it, so bursts per second never pass 1 / this.
local function getBurstDuration(stats)
    return math.max(1, stats.ShotsPerBurst or 1) * math.max(0, stats.TimeBetweenBurstShots or 0)
end

-- Shots (each one consumes one round and fires a whole formation) per second.
-- BaseFireRate is shots per second, or bursts per second in burst mode.
local function getShotsPerSecond(fireMode, stats)
    local fireRate = math.max(0.01, stats.BaseFireRate or 1)
    if fireMode ~= burstFireMode then return fireRate end
    local burstDuration = getBurstDuration(stats)
    if burstDuration > 0 then fireRate = math.min(fireRate, 1 / burstDuration) end
    return fireRate * math.max(1, stats.ShotsPerBurst or 1)
end

-- Models a weapon: projectile (pools.projectiles entry), formation, fire mode and stats
-- (BaseFireRate, ShotsPerBurst, TimeBetweenBurstShots, BaseClipSize, ReloadDuration).
-- Returns plain numbers.
function roll.modelWeapon(projectile, formationType, fireMode, stats)
    local projectileCount = roll.getProjectileCount(formationType)
    local damagePerShot = roll.getEffectiveHitDamage(projectile) * projectileCount
    local shotsPerSecond = getShotsPerSecond(fireMode, stats)
    local clipSize = math.max(1, stats.BaseClipSize or 1)
    local reloadSeconds = math.max(0, stats.ReloadDuration or 0)
    local magazineSeconds = clipSize / shotsPerSecond
    local magazineDamage = damagePerShot * clipSize
    return {
        projectileCount = projectileCount,
        damagePerShot = damagePerShot,
        shotsPerSecond = shotsPerSecond,
        burstDps = damagePerShot * shotsPerSecond,
        sustainedDps = magazineDamage / (magazineSeconds + reloadSeconds),
        magazineDamage = magazineDamage,
        magazineSeconds = magazineSeconds,
    }
end

-- Value at share p (0..1) of a list of numbers, interpolated between neighbours.
local function getPercentile(values, p)
    local sorted = {}
    for index, value in ipairs(values) do sorted[index] = value end
    table.sort(sorted)
    if #sorted == 0 then return 0 end
    local position = 1 + (#sorted - 1) * clamp(p, 0, 1)
    local lower = math.floor(position)
    local upper = math.min(#sorted, lower + 1)
    return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - lower)
end

-- pools.stockWeapons: list of { shortName, displayName, projectile = <pools.projectiles
-- style entry>, formationType, fireMode, stats = { BaseFireRate, ShotsPerBurst,
-- TimeBetweenBurstShots, BaseClipSize, ReloadDuration } }. Returns the baseline (medians
-- and ranges, plus rows = the model of every stock weapon), or nil when no stock weapon
-- could be modelled.
function roll.computeBaseline(stockWeapons)
    local rows = {}
    local lists = { sustainedDps = {}, burstDps = {}, magazineDamage = {}, magazineSeconds = {}, reload = {} }
    for _, weapon in ipairs(stockWeapons or {}) do
        local model = roll.modelWeapon(weapon.projectile, weapon.formationType, weapon.fireMode, weapon.stats)
        if model.sustainedDps > 0 then
            rows[#rows + 1] = { name = weapon.displayName or weapon.shortName, model = model }
            for key, list in pairs(lists) do
                list[#list + 1] = key == "reload" and (weapon.stats.ReloadDuration or 0) or model[key]
            end
        end
    end
    if #rows == 0 then return nil end
    return {
        weaponCount = #rows,
        sustainedDps = getPercentile(lists.sustainedDps, 0.5),
        burstDps = getPercentile(lists.burstDps, 0.5),
        magazineDamage = getPercentile(lists.magazineDamage, 0.5),
        magazineSecondsMin = getPercentile(lists.magazineSeconds, magazineSecondsLowPercentile),
        magazineSecondsMax = getPercentile(lists.magazineSeconds, magazineSecondsHighPercentile),
        reloadMin = getPercentile(lists.reload, 0),
        reloadMax = getPercentile(lists.reload, 1),
        rows = rows,
    }
end

-- The power band from the pools (main.lua copies config.powerBand there), or the default.
local function getPowerBand(pools)
    local band = pools.powerBand
    if type(band) == "table" and type(band.min) == "number" and type(band.max) == "number" and band.max >= band.min then
        return band
    end
    return roll.defaultPowerBand
end

-- Where a power sits in the band: 0 at its minimum, 1 at its maximum (may lie outside).
local function getBandPosition(power, band)
    if band.max <= band.min then return 0.5 end
    return (power - band.min) / (band.max - band.min)
end

function roll.getPowerTier(power, band)
    local position = getBandPosition(power, band or roll.defaultPowerBand)
    for _, step in ipairs(tierSteps) do
        if position < step.limit then return step.tier end
    end
    return "legendary"
end

-- 0 inside the band, otherwise how far outside it is (as a log ratio, so x2 too strong
-- and x0.5 too weak count the same).
local function getBandDistance(power, band)
    if power <= 0 then return math.huge end
    if power < band.min then return math.log(band.min / power) end
    if power > band.max then return math.log(power / band.max) end
    return 0
end

-- The reload for a magazine: partly random (reloadShare, 0..1, rolled once per recipe),
-- partly the magazine damage's share of its cap.
local function getReloadSeconds(baseline, reloadShare, magazineDamage, magazineDamageCap)
    local damagePosition = clamp(magazineDamage / magazineDamageCap, 0, 1)
    local position = reloadRandomShare * reloadShare + (1 - reloadRandomShare) * damagePosition
    return baseline.reloadMin + (baseline.reloadMax - baseline.reloadMin) * position
end

-- Lowest and highest BaseFireRate allowed: the stock range, and in burst mode no faster
-- than one burst after another.
local function getFireRateLimits(fireMode, stats, ranges)
    local range = ranges.BaseFireRate or { min = 0.5, max = 25 }
    local low, high = range.min, range.max
    if fireMode == burstFireMode then
        local burstDuration = getBurstDuration(stats)
        if burstDuration > 0 then high = math.min(high, 1 / burstDuration) end
    end
    return math.min(low, high), high
end

-- With clip and reload fixed, the BaseFireRate that gives the target sustained DPS
-- (sustained = damagePerShot x clip / (clip / shotsPerSecond + reload)), within the limits.
-- Done last, it also takes out the error of rounding the clip.
local function solveExactFireRate(damagePerShot, clipSize, reloadSeconds, targetDps, shotsPerRateUnit, rateLow, rateHigh)
    local secondsPerMagazine = damagePerShot * clipSize / targetDps - reloadSeconds
    if secondsPerMagazine <= 0 then return rateHigh end
    return clamp(clipSize / secondsPerMagazine / shotsPerRateUnit, rateLow, rateHigh)
end

-- The magazine floor (see minClipShots) at this many shots per second; never below one
-- whole burst.
local function getClipFloor(shotsPerSecond, shotsPerRateUnit, bodyClipSize)
    local floor = math.max(minClipShots, math.ceil(minMagazineSeconds * shotsPerSecond - 1e-9))
    if bodyClipSize and bodyClipSize >= 1 then floor = math.min(floor, math.floor(bodyClipSize)) end
    return math.max(shotsPerRateUnit, floor)
end

-- Solves fire rate, clip size and reload so that a weapon with this damage per shot lands
-- on the target sustained DPS. plan: { targetPower, magazineSeconds, reloadShare,
-- bodyClipSize }. Returns BaseFireRate, BaseClipSize, ReloadDuration; the caller models
-- the result.
local function solveFireRate(damagePerShot, fireMode, stats, ranges, baseline, plan)
    local shotsPerRateUnit = fireMode == burstFireMode and math.max(1, stats.ShotsPerBurst or 1) or 1
    local rateLow, rateHigh = getFireRateLimits(fireMode, stats, ranges)
    local targetDps = plan.targetPower * baseline.sustainedDps
    local magazineDamageCap = magazineDamageCapMultiplier * baseline.magazineDamage
    local magazineSeconds = plan.magazineSeconds
    local reloadSeconds = getReloadSeconds(baseline, plan.reloadShare, 0, magazineDamageCap)
    local fireRate, clipSize = rateLow, shotsPerRateUnit
    for _ = 1, solverPasses do
        -- sustained = damagePerShot x shotsPerSecond x m / (m + reload), solved for shotsPerSecond.
        local shotsPerSecond = targetDps * (magazineSeconds + reloadSeconds) / (magazineSeconds * damagePerShot)
        fireRate = clamp(shotsPerSecond / shotsPerRateUnit, rateLow, rateHigh)
        shotsPerSecond = fireRate * shotsPerRateUnit
        local clipFloor = getClipFloor(shotsPerSecond, shotsPerRateUnit, plan.bodyClipSize)
        clipSize = math.max(clipFloor, math.floor(magazineSeconds * shotsPerSecond + 0.5))
        -- The damage cap, relaxed to the floor: a heavy shot still gets its minimum magazine.
        local maxClipSize = math.max(clipFloor, math.floor(magazineDamageCap / damagePerShot))
        if clipSize > maxClipSize then
            -- The capped clip empties sooner, so the gun must fire faster to keep the target:
            -- sustained = damagePerShot x clip / (clip / shotsPerSecond + reload).
            clipSize = maxClipSize
            local secondsPerMagazine = damagePerShot * clipSize / targetDps - reloadSeconds
            local neededShotsPerSecond = secondsPerMagazine > 0 and clipSize / secondsPerMagazine or math.huge
            fireRate = clamp(neededShotsPerSecond / shotsPerRateUnit, rateLow, rateHigh)
        end
        reloadSeconds = getReloadSeconds(baseline, plan.reloadShare, damagePerShot * clipSize, magazineDamageCap)
    end
    -- The exact rate for the final clip; a faster rate can raise the floor, so check twice.
    for _ = 1, 2 do
        fireRate = solveExactFireRate(damagePerShot, clipSize, reloadSeconds, targetDps, shotsPerRateUnit, rateLow, rateHigh)
        local clipFloor = getClipFloor(fireRate * shotsPerRateUnit, shotsPerRateUnit, plan.bodyClipSize)
        if clipSize >= clipFloor then break end
        clipSize = clipFloor
        reloadSeconds = getReloadSeconds(baseline, plan.reloadShare, damagePerShot * clipSize, magazineDamageCap)
    end
    return fireRate, clipSize, reloadSeconds
end

------------------------------------------------------------------------------
-- Card faces
------------------------------------------------------------------------------
-- Card faces: { kind, label, title, detail, iconPath (or nil), tier (or nil) }. The six
-- reel kinds, in reveal order: phase 1 shows the first three, phase 2 the last three.
-- PATTERN stops last, right before the equip: it changes the weapon the most.
roll.reelKinds = { "body", "shot", "speed", "magazine", "power", "pattern" }

function roll.getBodyFace(body)
    return { kind = "body", label = "BODY", title = body.displayName, detail = "Model, sounds and animations", iconPath = body.iconPath }
end

-- projectile: an entry of pools.projectiles (see roll.createRecipe).
function roll.getShotFace(projectile)
    local parts = {
        "Damage " .. formatNumber(projectile.damage or 0),
        "speed " .. formatNumber(projectile.speed or 0),
    }
    if (projectile.homingScale or 0) > 0 then parts[#parts + 1] = "homing" end
    if (projectile.maxBounces or 0) > 0 then parts[#parts + 1] = "bounces" end
    if (projectile.maxPiercings or 0) > 0 then parts[#parts + 1] = "pierces" end
    if (projectile.explosionRadius or 0) > 0 then parts[#parts + 1] = "explodes" end
    return { kind = "shot", label = "SHOT", title = roll.getProjectileWords(projectile.shortName), detail = table.concat(parts, ", ") }
end

-- "8.4 shots/s" and "Auto", or "Burst x3, 2.1 bursts/s" (fireRate is BaseFireRate).
function roll.getSpeedFace(shotsPerSecond, fireMode, shotsPerBurst, fireRate)
    local detail = roll.getFireModeText(fireMode, shotsPerBurst)
    if fireMode == burstFireMode then detail = detail .. ", " .. formatNumber(fireRate) .. " bursts/s" end
    return { kind = "speed", label = "SPEED", title = formatNumber(shotsPerSecond) .. " shots/s", detail = detail }
end

local function getProjectileCountText(formationType)
    local count = roll.getProjectileCount(formationType)
    return count == 1 and "1 projectile per shot" or string.format("%d projectiles per shot", count)
end

function roll.getPatternFace(formationType)
    return { kind = "pattern", label = "PATTERN", title = roll.getFormationName(formationType), detail = getProjectileCountText(formationType) }
end

function roll.getMagazineFace(clipSize, reloadSeconds)
    return {
        kind = "magazine",
        label = "MAGAZINE",
        title = "Clip " .. tostring(math.floor(clipSize)),
        detail = "Reload " .. formatNumber(reloadSeconds) .. " s",
    }
end

-- "x1.2" as a short text.
local function getPowerText(power)
    return string.format("x%.1f", power)
end

-- The tier and power; tier also gives the card its colour once the reel stops.
function roll.getPowerFace(power, band, sustainedDps)
    local tier = roll.getPowerTier(power, band)
    return {
        kind = "power",
        label = "POWER",
        title = tier:upper() .. " " .. getPowerText(power),
        detail = string.format("About %s damage/s", formatNumber(sustainedDps or 0)),
        tier = tier,
    }
end

local reelKindIndex = {}
for index, kind in ipairs(roll.reelKinds) do reelKindIndex[kind] = index end

local function rollFireMode()
    return math.random(0, 1) == 0 and automaticFireMode or burstFireMode
end

-- A random face of a reel kind ("body" ... "pattern", or its index 1..6 in roll.reelKinds)
-- while it spins. The values are plausible, not the roll's.
function roll.getRandomFace(pools, kind)
    if type(kind) == "number" then kind = roll.reelKinds[kind] end
    local ranges = pools.ranges or {}
    if kind == "body" then return roll.getBodyFace(pickRandom(pools.bodies)) end
    if kind == "shot" then return roll.getShotFace(pickRandom(pools.projectiles)) end
    if kind == "pattern" then return roll.getPatternFace(math.random(0, lastFormationType)) end
    if kind == "speed" then
        local fireMode = rollFireMode()
        local shotsPerBurst = ranges.ShotsPerBurst and math.max(1, rollInRange(ranges.ShotsPerBurst)) or 3
        local fireRate = ranges.BaseFireRate and rollInRange(ranges.BaseFireRate) or 5
        if fireMode == burstFireMode then fireRate = math.min(fireRate, 5) end
        local shotsPerSecond = fireMode == burstFireMode and fireRate * shotsPerBurst or fireRate
        return roll.getSpeedFace(shotsPerSecond, fireMode, shotsPerBurst, fireRate)
    end
    if kind == "magazine" then
        -- Like a real roll: seconds of fire per magazine times a fire rate, so the flicker
        -- shows the clip sizes forged weapons get, not the Minigun's 200 every other card.
        local fireRate = ranges.BaseFireRate and rollInRange(ranges.BaseFireRate) or 5
        local baseline = pools.baseline
        local magazineSeconds = baseline and rollInRange({ min = baseline.magazineSecondsMin, max = baseline.magazineSecondsMax }) or 4
        local reloadSeconds = ranges.ReloadDuration and rollInRange(ranges.ReloadDuration) or 2
        return roll.getMagazineFace(math.max(1, math.floor(fireRate * magazineSeconds + 0.5)), reloadSeconds)
    end
    local band = getPowerBand(pools)
    local power = band.min + math.random() * (band.max - band.min)
    local baselineDps = pools.baseline and pools.baseline.sustainedDps or 100
    return roll.getPowerFace(power, band, power * baselineDps)
end

-- "Auto Rifle / Fireball / Triple Arc x3" and "8.4 shots/s auto, clip 24, reload 2.1 s, power x1.2"
local function describeWeapon(body, projectileWords, formationType, fireMode, stats, model)
    local partsLine = string.format("%s / %s / %s x%d", body.displayName, projectileWords,
        roll.getFormationName(formationType), model.projectileCount)
    local statsLine = string.format("%s shots/s %s, clip %d, reload %s s, power %s",
        formatNumber(model.shotsPerSecond), roll.getFireModeText(fireMode, stats.ShotsPerBurst):lower(),
        math.floor(stats.BaseClipSize), formatNumber(stats.ReloadDuration), getPowerText(model.power))
    return partsLine .. "\n" .. statsLine
end

------------------------------------------------------------------------------
-- The recipe
------------------------------------------------------------------------------

-- Stock weapons trade fire rate against mod trigger chance: slow weapons get a high
-- multiplier. This puts the rolled weapon on the same line.
local function deriveTriggerRollMultiplier(fireRate, fireRateRange, multiplierRange)
    if fireRateRange.min <= 0 or fireRateRange.max <= fireRateRange.min then return multiplierRange.max end
    local position = (math.log(fireRate) - math.log(fireRateRange.min))
        / (math.log(fireRateRange.max) - math.log(fireRateRange.min))
    position = math.max(0, math.min(1, position))
    return multiplierRange.max + (multiplierRange.min - multiplierRange.max) * position
end

-- Removes combinations that no stock weapon has and that would make the weapon misbehave.
local function applyConstraints(stats, fireMode, ranges)
    if stats.MinDistanceDamageFalloff and stats.MaxDistanceDamageFalloff
        and stats.MinDistanceDamageFalloff > stats.MaxDistanceDamageFalloff then
        stats.MinDistanceDamageFalloff, stats.MaxDistanceDamageFalloff =
            stats.MaxDistanceDamageFalloff, stats.MinDistanceDamageFalloff
    end
    if stats.BaseSpread and stats.MaxSpread and stats.BaseSpread > stats.MaxSpread then
        stats.BaseSpread = stats.MaxSpread
    end
    if stats.BaseClipSize then stats.BaseClipSize = math.max(1, stats.BaseClipSize) end
    if stats.ShotsPerBurst then stats.ShotsPerBurst = math.max(1, stats.ShotsPerBurst) end

    -- A burst must finish before the next one starts.
    if fireMode == burstFireMode and stats.BaseFireRate and stats.ShotsPerBurst and stats.TimeBetweenBurstShots then
        local burstDuration = stats.ShotsPerBurst * stats.TimeBetweenBurstShots
        if burstDuration > 0 then
            stats.BaseFireRate = math.min(stats.BaseFireRate, 1 / burstDuration)
        end
    end

    if stats.BaseFireRate and ranges.BaseFireRate and ranges.WeaponModTriggerRollMultiplier then
        stats.WeaponModTriggerRollMultiplier = deriveTriggerRollMultiplier(
            stats.BaseFireRate, ranges.BaseFireRate, ranges.WeaponModTriggerRollMultiplier)
    end
end

-- Keys the weighted picks compare (see roll.pickWeighted).
local function getShortNameKey(entry) return entry.shortName end
local function getProjectileKey(entry) return entry.key end
local function getSelf(value) return value end

-- Formation numbers whose projectile count is below (direction -1) or above (+1) the
-- given one, or all of them (direction nil).
local function getFormationTypes(comparedCount, direction)
    local formationTypes = {}
    for formationType = 0, lastFormationType do
        local count = roll.getProjectileCount(formationType)
        if direction == nil or (direction < 0 and count < comparedCount) or (direction > 0 and count > comparedCount) then
            formationTypes[#formationTypes + 1] = formationType
        end
    end
    return formationTypes
end

-- The size group (formationSizeGroups entry) of a projectile count.
function roll.getFormationSizeGroup(count)
    for _, group in ipairs(formationSizeGroups) do
        if count <= group.maxCount then return group end
    end
    return formationSizeGroups[#formationSizeGroups]
end

-- Base weight of every formation: its group's share split among the group's formations.
local formationBaseWeights = {}
do
    local groupSizes = {}
    for formationType = 0, lastFormationType do
        local group = roll.getFormationSizeGroup(roll.getProjectileCount(formationType))
        groupSizes[group] = (groupSizes[group] or 0) + 1
    end
    for formationType = 0, lastFormationType do
        local group = roll.getFormationSizeGroup(roll.getProjectileCount(formationType))
        formationBaseWeights[formationType] = group.share / groupSizes[group]
    end
end

function roll.getFormationWeight(formationType)
    return formationBaseWeights[formationType] or 0
end

-- Modelled hit damage per projectile, cached (the balancer asks for it often).
local hitDamageCache = setmetatable({}, { __mode = "k" })
local function getHitDamage(projectile)
    local damage = hitDamageCache[projectile]
    if damage == nil then
        damage = roll.getEffectiveHitDamage(projectile)
        hitDamageCache[projectile] = damage
    end
    return damage
end

-- Weight of a projectile for a wanted hit damage: log-normal around it (see projectileFitSpread).
local function getProjectileFitWeight(projectile, wantedHitDamage)
    local damage = getHitDamage(projectile)
    if damage <= 0 or wantedHitDamage <= 0 then return minProjectileFitWeight end
    local logRatio = math.log(damage / wantedHitDamage)
    return math.max(minProjectileFitWeight, math.exp(-logRatio * logRatio / (2 * projectileFitSpread ^ 2)))
end

-- Projectiles with a lower (direction -1) or higher (+1) modelled hit damage than the
-- given one, never the held one (heldKey); all others when none qualifies.
local function getProjectilesTowards(projectiles, comparedDamage, direction, heldKey)
    local chosen, others = {}, {}
    for _, projectile in ipairs(projectiles) do
        if projectile.key ~= heldKey then
            others[#others + 1] = projectile
            local damage = getHitDamage(projectile)
            if (direction < 0 and damage < comparedDamage) or (direction > 0 and damage > comparedDamage) then
                chosen[#chosen + 1] = projectile
            end
        end
    end
    if #chosen > 0 then return chosen end
    return #others > 0 and others or projectiles
end

-- Picks a projectile from candidates whose hit damage suits wantedHitDamage, with the
-- no-repeat weights.
local function pickProjectileFor(candidates, wantedHitDamage, history, current)
    return roll.pickWeighted(candidates, getProjectileKey, current.projectile, history.projectiles,
        function(projectile) return getProjectileFitWeight(projectile, wantedHitDamage) end)
end

-- A list without one value (the held formation), so a re-pick can never give it back.
local function withoutValue(list, value)
    local kept = {}
    for _, entry in ipairs(list) do
        if entry ~= value then kept[#kept + 1] = entry end
    end
    return kept
end

local function toLowerCaseSet(names)
    local set = {}
    for _, name in ipairs(names or {}) do set[name:lower()] = true end
    return set
end

-- The stock weapon a body is (pools.stockWeapons entry), or nil.
local function findStockWeapon(pools, bodyName)
    for _, weapon in ipairs(pools.stockWeapons or {}) do
        if weapon.shortName == bodyName then return weapon end
    end
    return nil
end

-- Rolls the plan the solver aims for: a power within the band, seconds of fire per
-- magazine within the stock spread, the random part of the reload, and the fire rate
-- style: a preferred rate within bodyFireRateLowFactor..HighFactor of the body's stock
-- rate (the window the balancer tries to stay in), all in shots per second. From the
-- preferred rate follows the damage per shot the parts should have.
local function rollBalancePlan(band, baseline, pools, bodyName, fireMode, stats)
    local plan = {
        targetPower = band.min + math.random() * (band.max - band.min),
        magazineSeconds = baseline.magazineSecondsMin
            + math.random() * (baseline.magazineSecondsMax - baseline.magazineSecondsMin),
        reloadShare = math.random(),
    }
    local shotsPerRateUnit = fireMode == burstFireMode and math.max(1, stats.ShotsPerBurst or 1) or 1
    local rateLow, rateHigh = getFireRateLimits(fireMode, stats, pools.ranges)
    local lowShots, highShots = rateLow * shotsPerRateUnit, rateHigh * shotsPerRateUnit
    local stockWeapon = findStockWeapon(pools, bodyName)
    local bodyShotsPerSecond = stockWeapon and getShotsPerSecond(stockWeapon.fireMode, stockWeapon.stats)
        or math.sqrt(lowShots * highShots)
    plan.bodyClipSize = stockWeapon and stockWeapon.stats.BaseClipSize or nil
    local windowLow = clamp(bodyShotsPerSecond * bodyFireRateLowFactor, lowShots, highShots)
    local windowHigh = clamp(bodyShotsPerSecond * bodyFireRateHighFactor, lowShots, highShots)
    plan.rateWindow = { min = windowLow, max = windowHigh }
    plan.shotsPerSecond = math.exp(math.log(windowLow) + math.random() * (math.log(windowHigh) - math.log(windowLow)))
    local reloadGuess = (baseline.reloadMin + baseline.reloadMax) / 2
    plan.damagePerShot = plan.targetPower * baseline.sustainedDps * (plan.magazineSeconds + reloadGuess)
        / (plan.magazineSeconds * plan.shotsPerSecond)
    return plan
end

-- 0 inside the fire rate window, otherwise how far outside (log ratio).
local function getRateWindowDistance(shotsPerSecond, window)
    if shotsPerSecond < window.min then return math.log(window.min / shotsPerSecond) end
    if shotsPerSecond > window.max then return math.log(shotsPerSecond / window.max) end
    return 0
end

-- Solves one combination of parts. Returns { fireRate, clipSize, reloadSeconds, model,
-- distance (outside the band, 0 inside), targetDistance (from the rolled target),
-- rateDistance (outside the fire rate window) }.
local function evaluateParts(projectile, formationType, fireMode, stats, pools, baseline, band, plan)
    local damagePerShot = getHitDamage(projectile) * roll.getProjectileCount(formationType)
    local fireRate, clipSize, reloadSeconds = solveFireRate(math.max(damagePerShot, 0.001), fireMode, stats,
        pools.ranges, baseline, plan)
    local solvedStats = {
        BaseFireRate = fireRate, BaseClipSize = clipSize, ReloadDuration = reloadSeconds,
        ShotsPerBurst = stats.ShotsPerBurst, TimeBetweenBurstShots = stats.TimeBetweenBurstShots,
    }
    local model = roll.modelWeapon(projectile, formationType, fireMode, solvedStats)
    model.power = model.sustainedDps / baseline.sustainedDps
    return {
        fireRate = fireRate, clipSize = clipSize, reloadSeconds = reloadSeconds,
        model = model, distance = getBandDistance(model.power, band),
        targetDistance = math.abs(math.log(model.power / plan.targetPower)),
        rateDistance = getRateWindowDistance(model.shotsPerSecond, plan.rateWindow),
    }
end

-- Lower is better: being outside the band weighs far more than missing the target or
-- the fire rate window.
local function getAttemptScore(result)
    return result.distance * 100 + result.targetDistance + rateWindowWeight * result.rateDistance
end

local function isAcceptable(result)
    return result.distance == 0 and result.targetDistance <= targetTolerance and result.rateDistance == 0
end

-- The damage per shot that would have hit the target inside the fire rate window, from
-- a result: the power miss and the rate miss both scale it.
local function getWantedDamagePerShot(result, plan)
    local model = result.model
    local windowRate = clamp(model.shotsPerSecond, plan.rateWindow.min, plan.rateWindow.max)
    return model.damagePerShot * (plan.targetPower / model.power) * (model.shotsPerSecond / windowRate)
end

-- Tries combinations until one lands in the band near its target and fire rate window.
-- The projectile is re-picked first (towards the damage per shot that was missing, so a
-- big pattern gets lighter projectiles); the formation changes only when many projectile
-- tries still leave the weapon outside the band. Bounded by maxBalanceAttempts; keeps the
-- best one when none lands (inside the band but off its target: the pattern is kept and
-- the power sits wherever the floors allow within the band).
local function balanceParts(parts, fireMode, stats, pools, history, current, baseline, band, plan)
    local best, projectileRepicks, formationChanged = nil, 0, false
    for attempt = 1, maxBalanceAttempts do
        local result = evaluateParts(parts.projectile, parts.formationType, fireMode, stats, pools, baseline, band, plan)
        result.projectile, result.formationType, result.attempts = parts.projectile, parts.formationType, attempt
        result.formationChanged = formationChanged
        if best == nil or getAttemptScore(result) < getAttemptScore(best) then best = result end
        if isAcceptable(result) or attempt == maxBalanceAttempts then break end

        local wantedDamagePerShot = getWantedDamagePerShot(result, plan)
        local direction = wantedDamagePerShot < result.model.damagePerShot and -1 or 1
        local count = roll.getProjectileCount(parts.formationType)
        local formations = withoutValue(getFormationTypes(count, direction), current.formation)
        if projectileRepicks >= maxProjectileRepicks and best.distance > 0 and #formations > 0 then
            projectileRepicks = 0
            formationChanged = true
            parts.formationType = roll.pickWeighted(formations, getSelf, current.formation, history.formations,
                roll.getFormationWeight)
        else
            projectileRepicks = projectileRepicks + 1
            local candidates = getProjectilesTowards(pools.projectiles, getHitDamage(parts.projectile), direction,
                current.projectile)
            parts.projectile = pickProjectileFor(candidates, wantedDamagePerShot / count, history, current)
        end
    end
    return best
end

-- pools.bodies:      list of { shortName = "DA_Weapon_Sniper", displayName = "Sniper", iconPath = <path or nil> }
-- pools.projectiles: list of { key = <full object name>, shortName = "DA_Projectile_Fireball",
--                    damage, speed, explosionRadius, homingScale, maxBounces, maxPiercings,
--                    proximityRadius, proximityMultiplier, damageAreaChance (0..1, 0 = none),
--                    childCount, childDamage, childExplosionRadius }
-- pools.ranges:      { <stat name> = { min = n, max = n, isInteger = bool } }
-- pools.stockDisplayNames: list of every stock weapon's name (dual wield ones too); the
--                    forged name is never one of them.
-- pools.stockWeapons: the stock weapons for the power baseline (see roll.computeBaseline).
-- pools.baseline (optional): roll.computeBaseline(pools.stockWeapons), computed when missing.
-- pools.powerBand (optional): { min, max } as multiples of the stock median sustained DPS.
-- history (optional): from roll.createHistory / roll.addToHistory; recent parts roll less.
-- current (optional): { body = <body short name>, projectile = <projectile key>,
--                    formation = <number> }, each may be nil; the held parts never roll.
-- Returns a table of plain values, enough to build the weapon again later, with the six
-- reel faces in recipe.faces (in roll.reelKinds order), the result card in
-- recipe.resultFace, and the power model's numbers in recipe.model.
function roll.createRecipe(pools, history, current)
    history = history or roll.createHistory()
    current = current or {}
    local baseline = pools.baseline or roll.computeBaseline(pools.stockWeapons)
    if baseline == nil then error("no stock weapon could be modelled for the power baseline") end
    local band = getPowerBand(pools)

    local body = roll.pickWeighted(pools.bodies, getShortNameKey, current.body, history.bodies)
    local fireMode = rollFireMode()

    -- Stats the model does not use (spread, recoil, falloff...) still roll over the stock range.
    local stats = {}
    for statName, range in pairs(pools.ranges) do
        stats[statName] = rollInRange(range)
    end
    local plan = rollBalancePlan(band, baseline, pools, body.shortName, fireMode, stats)
    -- The formation first (size weights), then a projectile whose hit damage suits it.
    local formationType = roll.pickWeighted(getFormationTypes(), getSelf, current.formation, history.formations,
        roll.getFormationWeight)
    local parts = {
        formationType = formationType,
        projectile = pickProjectileFor(pools.projectiles,
            plan.damagePerShot / roll.getProjectileCount(formationType), history, current),
    }
    local balanced = balanceParts(parts, fireMode, stats, pools, history, current, baseline, band, plan)
    stats.BaseFireRate = balanced.fireRate
    stats.BaseClipSize = balanced.clipSize
    stats.ReloadDuration = balanced.reloadSeconds
    applyConstraints(stats, fireMode, pools.ranges)

    local projectile, formationType, model = balanced.projectile, balanced.formationType, balanced.model
    model.attempts = balanced.attempts
    model.formationChanged = balanced.formationChanged
    model.preferredShotsPerSecond = plan.shotsPerSecond
    model.targetPower = plan.targetPower
    model.baselineSustainedDps = baseline.sustainedDps

    local projectileWords = roll.getProjectileWords(projectile.shortName)
    local displayName = roll.buildWeaponName(projectileWords, body.displayName, toLowerCaseSet(pools.stockDisplayNames))
    local tier = roll.getPowerTier(model.power, band)
    return {
        bodyName = body.shortName,
        projectileKey = projectile.key,
        projectileName = projectile.shortName,
        formationType = formationType,
        fireMode = fireMode,
        stats = stats,
        model = model,
        tier = tier,
        displayName = displayName,
        description = string.format("Forged on the anvil: %s firing %s shots in a %s pattern",
            body.displayName, projectileWords, roll.getFormationName(formationType):lower()),
        faces = {
            roll.getBodyFace(body),
            roll.getShotFace(projectile),
            roll.getSpeedFace(model.shotsPerSecond, fireMode, stats.ShotsPerBurst, stats.BaseFireRate),
            roll.getMagazineFace(stats.BaseClipSize, stats.ReloadDuration),
            roll.getPowerFace(model.power, band, model.sustainedDps),
            roll.getPatternFace(formationType),
        },
        resultFace = {
            label = "FORGED WEAPON - " .. tier:upper(),
            title = displayName,
            -- The reels are gone while this card stays, so it carries the whole roll.
            detail = describeWeapon(body, projectileWords, formationType, fireMode, stats, model),
            iconPath = body.iconPath,
            tier = tier,
        },
    }
end

return roll
