-- WeaponAnvil: the timeline of the two-phase slot machine reveal.
-- Copyright (C) 2026 AutoComput
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- Pure Lua: no game calls, so it can be read and tested on its own. Given the seconds
-- since the key press, reveal.getState says which step of the reveal is on, which reels
-- are shown and how far they have rolled. main.lua draws that with cards.lua.
--
-- Steps, in order (the state machine; each starts when the previous one ends):
--   phase1Spin  three reels (BODY | SHOT | SPEED) roll and stop left to right
--   phase1Hold  the stopped reels stay so they can be read
--   phase1Fade  they fade out
--   phase2Spin  three new reels (MAGAZINE | POWER | PATTERN) in the same places roll and stop;
--               PATTERN, which changes the weapon the most, is the last and waits longest
--   phase2Hold  the weapon is equipped as this starts (anvil slam, result card); reels stay
--   phase2Fade  the reels fade out; the result card stays
--   result      only the result card shows (the fast loop is off)
--   resultFade  the result card fades out
--   done        nothing left on screen
local reveal = {}

-- Seconds after its phase starts at which each reel stops, left to right. Phase 2's last
-- reel (PATTERN) waits 1.0 s after the one before it instead of 0.6 s, for suspense.
local phase1LockSeconds = { 1.0, 1.6, 2.2 }
local phase2LockSeconds = { 1.0, 1.6, 2.6 }
-- Full turns of the drum per reel (one turn = one pass of every card) before it stops.
reveal.reelTurns = { 1, 2, 3 }
-- Phase 1's stopped reels stay this long, then fade out over phaseFadeSeconds.
reveal.phaseHoldSeconds = 0.6
reveal.phaseFadeSeconds = 0.4
-- After the equip: phase 2's reels stay reelHoldSeconds, then fade over reelFadeSeconds;
-- the result card stays until resultShowSeconds, then fades over resultFadeSeconds.
reveal.reelHoldSeconds = 1.0
reveal.reelFadeSeconds = 0.6
reveal.resultShowSeconds = 12
reveal.resultFadeSeconds = 0.6
-- A stopping reel's centre card and the result card "pop": grow by popAmount and shrink back.
reveal.popSeconds = 0.15
reveal.popAmount = 0.12

-- Phase times are kept relative to the phase start, so "start + lock" seen from outside
-- can come back a hair short after subtracting the start again. A reel counts as stopped
-- this close to its lock time.
local lockToleranceSeconds = 1e-9
-- Shared with sounds.lua, so a reel's stop sound fires on the tick that shows it stopped.
reveal.lockToleranceSeconds = lockToleranceSeconds

local function getLastLock(lockSeconds)
    return lockSeconds[#lockSeconds]
end

local phase2StartSeconds = getLastLock(phase1LockSeconds) + reveal.phaseHoldSeconds + reveal.phaseFadeSeconds

-- kinds: the roll.reelKinds shown on the three reels.
reveal.phases = {
    { kinds = { "body", "shot", "speed" }, startSeconds = 0, lockSeconds = phase1LockSeconds },
    { kinds = { "magazine", "power", "pattern" }, startSeconds = phase2StartSeconds, lockSeconds = phase2LockSeconds },
}
-- The weapon is equipped when phase 2's last reel (PATTERN) stops (5.8 seconds in).
reveal.equipSeconds = phase2StartSeconds + getLastLock(phase2LockSeconds)

-- The steps as { name, endSeconds } (seconds since the key press), in order.
local steps = {
    { name = "phase1Spin", endSeconds = getLastLock(phase1LockSeconds) },
    { name = "phase1Hold", endSeconds = getLastLock(phase1LockSeconds) + reveal.phaseHoldSeconds },
    { name = "phase1Fade", endSeconds = phase2StartSeconds },
    { name = "phase2Spin", endSeconds = reveal.equipSeconds },
    { name = "phase2Hold", endSeconds = reveal.equipSeconds + reveal.reelHoldSeconds },
    { name = "phase2Fade", endSeconds = reveal.equipSeconds + reveal.reelHoldSeconds + reveal.reelFadeSeconds },
    { name = "result", endSeconds = reveal.equipSeconds + reveal.resultShowSeconds },
    { name = "resultFade", endSeconds = reveal.equipSeconds + reveal.resultShowSeconds + reveal.resultFadeSeconds },
}
-- Which phase's reels each step shows (nil: none).
local stepPhaseIndex = { phase1Spin = 1, phase1Hold = 1, phase1Fade = 1, phase2Spin = 2, phase2Hold = 2, phase2Fade = 2 }
-- Steps whose reels fade, and the step before them (whose end is where the fade starts).
local fadingSteps = { phase1Fade = true, phase2Fade = true }

local function getStepIndex(elapsed)
    for index, step in ipairs(steps) do
        if elapsed < step.endSeconds then return index end
    end
    return nil
end

-- How many reels of a phase have stopped, phaseElapsed seconds after the phase started.
function reveal.getLockedCount(phase, phaseElapsed)
    local count = 0
    for _, lockSeconds in ipairs(phase.lockSeconds) do
        if phaseElapsed >= lockSeconds - lockToleranceSeconds then count = count + 1 end
    end
    return count
end

-- The state of the reveal elapsed seconds after the key press:
-- { name, phaseIndex (or nil), phaseElapsed, lockedCount, reelFade (1 shown .. 0 gone),
--   isEquipDue, resultElapsed (or nil before the equip), resultOpacity }.
function reveal.getState(elapsed)
    elapsed = math.max(0, elapsed)
    local stepIndex = getStepIndex(elapsed)
    local name = stepIndex and steps[stepIndex].name or "done"
    local state = {
        name = name,
        phaseIndex = stepPhaseIndex[name],
        phaseElapsed = 0,
        lockedCount = 0,
        reelFade = 1,
        isEquipDue = elapsed >= reveal.equipSeconds,
        resultElapsed = nil,
        resultOpacity = 1,
    }
    if state.phaseIndex then
        local phase = reveal.phases[state.phaseIndex]
        state.phaseElapsed = elapsed - phase.startSeconds
        state.lockedCount = reveal.getLockedCount(phase, state.phaseElapsed)
    end
    if fadingSteps[name] then
        local fadeStart = steps[stepIndex - 1].endSeconds
        local fadeLength = steps[stepIndex].endSeconds - fadeStart
        state.reelFade = 1 - (elapsed - fadeStart) / fadeLength
    end
    if state.isEquipDue then
        state.resultElapsed = elapsed - reveal.equipSeconds
        if name == "resultFade" then
            state.resultOpacity = 1 - (state.resultElapsed - reveal.resultShowSeconds) / reveal.resultFadeSeconds
        elseif name == "done" then
            state.resultOpacity = 0
        end
    end
    return state
end

-- How far a reel's drum has rolled: rows rolled so far (fast at first, slowing down with
-- a cubic ease-out), the rows at the stop (cardCount x turns), whether it has stopped and
-- the seconds since it stopped (nil before).
function reveal.getReelMotion(phase, reelIndex, phaseElapsed, cardCount)
    local lockSeconds = phase.lockSeconds[reelIndex]
    local finalRows = cardCount * reveal.reelTurns[reelIndex]
    local progress = math.max(0, math.min(1, phaseElapsed / lockSeconds))
    local rolledRows = finalRows * (1 - (1 - progress) ^ 3)
    local isLocked = phaseElapsed >= lockSeconds - lockToleranceSeconds
    if isLocked then rolledRows = finalRows end
    return rolledRows, finalRows, isLocked, isLocked and math.max(0, phaseElapsed - lockSeconds) or nil
end

-- Scale of a popping card secondsSincePop after the pop started (1 = normal size).
function reveal.getPopScale(secondsSincePop)
    if secondsSincePop == nil or secondsSincePop < 0 or secondsSincePop >= reveal.popSeconds then return 1 end
    return 1 + reveal.popAmount * math.sin(math.pi * secondsSincePop / reveal.popSeconds)
end

-- Whether the reveal needs the fast loop: always but while only the result card waits.
function reveal.needsFastTicks(elapsed)
    return reveal.getState(elapsed).name ~= "result"
end

return reveal
