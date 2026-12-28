--[[
  @description Put a sound across a big empty room (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    Makes the selected tracks sound like they are in a large empty hall, as
    far away from you as you say: near, across the room, or all the way at
    the back. A voice at sound check, footsteps on an empty stage.

    With a time selection it only happens there. Without one it covers the
    whole track.

    The farther away something is, the less you hear of it directly and the
    more you hear of the room, and it loses a little of its top. That is what
    this changes. It uses ReaVerbate and ReaEQ, which come with REAPER. Your
    own effects, faders and automation are left alone.

    Run it again on the same section to pick another distance. To undo all
    of it later, delete the plug-ins called Big empty room and Distance.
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

local ROOM, AIR = 'Big empty room', 'Distance'
local GLIDE = 0.05
-- wet is how much of the room there is; dull is how much top the air takes.
local PLACES = {
  { name = 'near', wet = 0.35, dull = 0.15 },
  { name = 'across the room', wet = 0.6, dull = 0.5 },
  { name = 'all the way at the back', wet = 0.82, dull = 1 },
}

--- Find a ReaVerbate control by the start of its name.
local function param_named(track, fx, want)
  for p = 0, reaper.TrackFX_GetNumParams(track, fx) - 1 do
    local _, name = reaper.TrackFX_GetParamName(track, fx, p, '')
    if name:lower():sub(1, #want) == want then return p end
  end
end

local function add_room(track)
  local fx = reaper.TrackFX_AddByName(track, 'ReaVerbate (Cockos)', false, -1)
  if fx < 0 then return nil end
  reaper.TrackFX_SetNamedConfigParm(track, fx, 'renamed_name', ROOM)
  -- Only the room comes out of ReaVerbate; the plug-in's own wet control
  -- then decides how much of it replaces the direct sound.
  local want = { { 'wet', 0, 0.6 }, { 'dry', -60, 90 }, { 'room size', 88, 3 },
                 { 'dampening', 35, 3 }, { 'delay', 28, 3 } }
  for _, w in ipairs(want) do
    local p = param_named(track, fx, w[1])
    if not p then
      reaper.TrackFX_Delete(track, fx)
      return nil
    end
    if w[1] == 'dry' then reaper.TrackFX_SetParamNormalized(track, fx, p, 0)
    elseif not set_shown(track, fx, p, w[2], w[3]) then
      reaper.TrackFX_Delete(track, fx)
      return nil
    end
  end
  return fx
end

local function add_air(track)
  local fx = reaper.TrackFX_AddByName(track, 'ReaEQ (Cockos)', false, -1)
  if fx < 0 then return nil end
  reaper.TrackFX_SetNamedConfigParm(track, fx, 'renamed_name', AIR)
  reaper.TrackFX_SetNamedConfigParm(track, fx, 'BANDTYPE3', '1') -- high shelf
  if not (set_shown(track, fx, 9, 4000, 90) and set_shown(track, fx, 10, -9, 0.3)) then
    reaper.TrackFX_Delete(track, fx)
    return nil
  end
  return fx
end

local function wet_envelope(track, name, add)
  local fx, new = find_renamed(track, name), false
  if not fx then fx, new = add(track), true end
  if not fx then return nil end
  local wet = reaper.TrackFX_GetParamFromIdent(track, fx, ':wet')
  local env = wet and wet >= 0 and reaper.GetFXEnvelope(track, fx, wet, true)
  if env and new then start_dry(env) end
  return env
end

local function main()
  local count = reaper.CountSelectedTracks(0)
  if count == 0 then
    a11y.abort('No tracks selected. Select the tracks to put in the room.')
  end
  local start, finish = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)
  local whole = finish - start < 0.05
  local place = a11y.pick('How far away?', PLACES, function(p) return p.name end, nil,
    whole and 'The whole track.' or
      string.format('From %s to %s.', a11y.time_phrase(start), a11y.time_phrase(finish)))
  if not place then a11y.abort('Cancelled. Nothing changed.') end

  reaper.Undo_BeginBlock()
  local done, failed = 0, {}
  for i = 0, count - 1 do
    local track = reaper.GetSelectedTrack(0, i)
    local air = wet_envelope(track, AIR, add_air)
    local room = air and wet_envelope(track, ROOM, add_room)
    if room then
      for _, pair in ipairs({ { air, place.dull }, { room, place.wet } }) do
        if whole then
          reaper.DeleteEnvelopePointRange(pair[1], -1, math.huge)
          reaper.InsertEnvelopePoint(pair[1], 0, pair[2], 0, 0, false, true)
          reaper.Envelope_SortPoints(pair[1])
        else
          hold(pair[1], start, finish, pair[2], GLIDE, GLIDE)
        end
      end
      done = done + 1
    else
      local _, name = reaper.GetTrackName(track)
      failed[#failed + 1] = name
    end
  end
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('Put a sound across a big empty room', -1)

  if done == 0 then
    a11y.abort('Reaper would not add and set up ReaVerbate, so there is no room.')
  end
  local message = string.format('%s %s, %s.', a11y.plural(done, 'track'), place.name,
    whole and 'the whole way through' or
      string.format('from %s to %s', a11y.time_phrase(start), a11y.time_phrase(finish)))
  if #failed > 0 then
    message = message .. ' It could not be added to ' .. a11y.list_phrase(failed) .. '.'
  end
  a11y.speak(message)
end

a11y.run(main)
