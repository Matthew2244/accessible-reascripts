--[[
  @description Put a sound behind a door (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    Makes the selected tracks sound like they are in the next room with the
    door shut, then opens the door. The band you hear from the hallway, the
    party before somebody walks in.

    Make a time selection over the part that is behind the door. The door
    opens at the end of it. You choose how many seconds the door takes to
    open; half a second is an ordinary door.

    With the door shut, the highs are gone and it is quieter, the way a wall
    does it. It uses ReaEQ, which comes with REAPER, and automates that
    plug-in's wet control. Your own effects, faders and automation are left
    alone, and outside the time selection the tracks sound as they did.

    Run it on another section and it uses the same plug-in. To undo all of
    it later, delete the plug-in called Behind a door.
]]

local script_dir = ({ reaper.get_action_context() })[2]:match('^(.*[\\/])')
package.path = script_dir .. '../Lib/?.lua;' .. package.path
local loaded, a11y = pcall(require, 'a11y')
if not loaded then
  local m = 'Accessible ReaScripts: could not load the shared library Lib/a11y.lua. ' ..
            'Make sure the Lib folder sits next to the script folders.'
  if reaper.osara_outputMessage then reaper.osara_outputMessage(m) end
  reaper.ShowMessageBox(m, 'Accessible ReaScripts', 0)
  return
end

--------------------------------------------------------------------------

--- Set a control by the number it shows, and say whether it got there.
local function set_shown(track, fx, param, target, slack)
  local lo, hi = 0, 1
  for _ = 1, 40 do
    local mid = (lo + hi) / 2
    local _, text = reaper.TrackFX_FormatParamValueNormalized(track, fx, param, mid, '')
    local shown = tonumber((text or ''):match('%-?[%d%.]+')) or -math.huge
    if shown < target then lo = mid else hi = mid end
  end
  reaper.TrackFX_SetParamNormalized(track, fx, param, hi)
  local _, text = reaper.TrackFX_GetFormattedParamValue(track, fx, param, '')
  local got = tonumber((text or ''):match('%-?[%d%.]+'))
  return got ~= nil and math.abs(got - target) <= slack
end

--- Hold the wet control at `value` from start to finish, taking `glide`
--- seconds to change on each side. What was there outside stays.
local function hold(env, start, finish, value, glide_in, glide_out)
  local before, after = math.max(0, start - glide_in), finish + glide_out
  local _, was = reaper.Envelope_Evaluate(env, before, 0, 0)
  local _, will = reaper.Envelope_Evaluate(env, after, 0, 0)
  reaper.DeleteEnvelopePointRange(env, before, after + 0.0001)
  if before < start then reaper.InsertEnvelopePoint(env, before, was, 0, 0, false, true) end
  reaper.InsertEnvelopePoint(env, start, value, 0, 0, false, true)
  reaper.InsertEnvelopePoint(env, finish, value, 0, 0, false, true)
  reaper.InsertEnvelopePoint(env, after, will, 0, 0, false, true)
  reaper.Envelope_SortPoints(env)
end

--- A new effect starts out doing nothing anywhere.
local function start_dry(env)
  reaper.DeleteEnvelopePointRange(env, -1, math.huge)
  reaper.InsertEnvelopePoint(env, 0, 0, 0, 0, false, true)
  reaper.Envelope_SortPoints(env)
end

local function find_renamed(track, name)
  for fx = 0, reaper.TrackFX_GetCount(track) - 1 do
    local _, renamed = reaper.TrackFX_GetNamedConfigParm(track, fx, 'renamed_name')
    if renamed == name then return fx end
  end
end

local FX_NAME = 'Behind a door'
-- A wall lets the low end through and very little else.
local CUTOFF_HZ = 380
local QUIETER_DB = -7
local SWITCH = 0.01

local function find_or_add(track)
  local fx = find_renamed(track, FX_NAME)
  if fx then return fx, reaper.TrackFX_GetParamFromIdent(track, fx, ':wet'), false end
  fx = reaper.TrackFX_AddByName(track, 'ReaEQ (Cockos)', false, -1)
  if fx < 0 then return nil end
  reaper.TrackFX_SetNamedConfigParm(track, fx, 'renamed_name', FX_NAME)
  -- Two low passes, because one alone still leaves words clear.
  reaper.TrackFX_SetNamedConfigParm(track, fx, 'BANDTYPE2', '3')
  reaper.TrackFX_SetNamedConfigParm(track, fx, 'BANDTYPE3', '3')
  local ok = set_shown(track, fx, 6, CUTOFF_HZ, 10) and set_shown(track, fx, 9, CUTOFF_HZ, 10)
  -- The first band becomes a shelf over everything the low passes leave.
  reaper.TrackFX_SetNamedConfigParm(track, fx, 'BANDTYPE0', '1') -- high shelf
  ok = ok and set_shown(track, fx, 0, 20, 5) and set_shown(track, fx, 1, QUIETER_DB, 0.3)
  local wet = reaper.TrackFX_GetParamFromIdent(track, fx, ':wet')
  if not ok or not wet or wet < 0 then
    reaper.TrackFX_Delete(track, fx)
    return nil
  end
  return fx, wet, true
end

local function main()
  local count = reaper.CountSelectedTracks(0)
  if count == 0 then
    a11y.abort('No tracks selected. Select the tracks that should be behind the door.')
  end
  local start, finish = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)
  if finish - start < 0.1 then
    a11y.abort('No time selection. Select the part that should be behind the door. ' ..
               'The door opens at the end of it.')
  end
  local answer = a11y.prompt('Behind a door',
    string.format('Shut from %s. The door opens at %s. Seconds to open:',
      a11y.time_phrase(start), a11y.time_phrase(finish)),
    a11y.recall('door_seconds', '0.5'), 60)
  if not answer then a11y.abort('Cancelled. Nothing changed.') end
  local seconds = tonumber(answer)
  if not seconds or seconds < 0 then
    a11y.abort('That is not a number of seconds. Nothing changed.')
  end

  reaper.Undo_BeginBlock()
  local done, failed = 0, {}
  for i = 0, count - 1 do
    local track = reaper.GetSelectedTrack(0, i)
    local fx, wet, new = find_or_add(track)
    local env = fx and reaper.GetFXEnvelope(track, fx, wet, true)
    if env then
      if new then start_dry(env) end
      hold(env, start, finish, 1, SWITCH, math.max(seconds, SWITCH))
      done = done + 1
    else
      local _, name = reaper.GetTrackName(track)
      failed[#failed + 1] = name
    end
  end
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('Put a sound behind a door', -1)

  if done == 0 then
    a11y.abort('Reaper would not add and set up ReaEQ, so there is no door.')
  end
  a11y.remember('door_seconds', answer)
  local message = string.format('%s behind the door from %s. The door starts to open at %s and takes %s.',
    a11y.plural(done, 'track'), a11y.time_phrase(start), a11y.time_phrase(finish),
    a11y.time_phrase(math.max(seconds, SWITCH)))
  if #failed > 0 then
    message = message .. ' It could not be added to ' .. a11y.list_phrase(failed) .. '.'
  end
  a11y.speak(message)
end

a11y.run(main)
