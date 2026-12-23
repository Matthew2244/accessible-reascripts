--[[
  @description Play a section through a car radio (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    Makes the selected tracks sound like they are coming out of a small car
    radio for the length of the time selection, then opens them up to full
    sound. Good for an intro, a breakdown or an ending.

    You choose how many beats the opening up takes. It finishes at the end
    of the time selection, so the full sound lands there. Zero switches
    straight over.

    It uses ReaEQ, which comes with REAPER, and automates that plug-in's wet
    control. Your own effects, faders and automation are left alone, and the
    tracks sound exactly as before outside the time selection.

    Run it on another section and it uses the same plug-in. To undo all of
    it later, delete the plug-in called Car radio.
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

local FX_NAME = 'Car radio'
local LOW_HZ, HIGH_HZ = 420, 3000
-- Long enough not to click when it switches in or out.
local SWITCH = 0.01

--- Set a control by the number it shows, and say whether it got there.
local function set_shown(track, fx, param, target)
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
  return got ~= nil and math.abs(got - target) <= target * 0.02
end

--- @return fx index and its wet control, or nil. Nothing is left behind when
--- the plug-in is missing or will not take the settings.
local function find_or_add(track)
  for fx = 0, reaper.TrackFX_GetCount(track) - 1 do
    local _, renamed = reaper.TrackFX_GetNamedConfigParm(track, fx, 'renamed_name')
    if renamed == FX_NAME then
      return fx, reaper.TrackFX_GetParamFromIdent(track, fx, ':wet'), false
    end
  end
  local fx = reaper.TrackFX_AddByName(track, 'ReaEQ (Cockos)', false, -1)
  if fx < 0 then return nil end
  reaper.TrackFX_SetNamedConfigParm(track, fx, 'renamed_name', FX_NAME)
  reaper.TrackFX_SetNamedConfigParm(track, fx, 'BANDTYPE0', '4') -- high pass
  reaper.TrackFX_SetNamedConfigParm(track, fx, 'BANDTYPE3', '3') -- low pass
  local ok = set_shown(track, fx, 0, LOW_HZ) and set_shown(track, fx, 9, HIGH_HZ)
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
    a11y.abort('No tracks selected. Select the tracks that should come through the radio.')
  end
  local start, finish = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)
  if finish - start < 0.1 then
    a11y.abort('No time selection. Select the part of the song that should ' ..
               'come through the radio, then run this again.')
  end

  local answer = a11y.prompt('Car radio',
    string.format('From %s to %s. Beats to open up at the end; 0 to switch:',
      a11y.time_phrase(start), a11y.time_phrase(finish)),
    a11y.recall('radio_beats', '0'), 60)
  if not answer then a11y.abort('Cancelled. Nothing changed.') end
  local beats = tonumber(answer)
  if not beats or beats < 0 then
    a11y.abort('That is not a number of beats. Nothing changed.')
  end

  -- A beat is the bottom number of the time signature, as in the drop script.
  local _, measure = reaper.TimeMap2_timeToBeats(0, finish)
  local _, _, _, _, denominator = reaper.TimeMap_GetMeasureInfo(0, measure)
  local opens = finish - SWITCH
  if beats > 0 then
    opens = reaper.TimeMap2_QNToTime(0,
      reaper.TimeMap2_timeToQN(0, finish) - beats * 4 / (denominator or 4))
    if opens < start + SWITCH then
      a11y.abort(string.format('The time selection is shorter than %s beats. Nothing changed.', answer))
    end
  end

  reaper.Undo_BeginBlock()
  local done, failed = 0, {}
  for i = 0, count - 1 do
    local track = reaper.GetSelectedTrack(0, i)
    local fx, wet, new = find_or_add(track)
    local env = fx and reaper.GetFXEnvelope(track, fx, wet, true)
    if env then
      if new then
        reaper.DeleteEnvelopePointRange(env, -1, math.huge)
        reaper.InsertEnvelopePoint(env, 0, 0, 0, 0, false, true)
        reaper.Envelope_SortPoints(env)
      end
      local before = math.max(0, start - SWITCH)
      local _, was = reaper.Envelope_Evaluate(env, before, 0, 0)
      local _, after = reaper.Envelope_Evaluate(env, finish, 0, 0)
      reaper.DeleteEnvelopePointRange(env, before, finish + 0.0001)
      if start > 0 then reaper.InsertEnvelopePoint(env, before, was, 0, 0, false, true) end
      reaper.InsertEnvelopePoint(env, start, 1, 0, 0, false, true)
      reaper.InsertEnvelopePoint(env, opens, 1, 0, 0, false, true)
      reaper.InsertEnvelopePoint(env, finish, after, 0, 0, false, true)
      reaper.Envelope_SortPoints(env)
      done = done + 1
    else
      local _, name = reaper.GetTrackName(track)
      failed[#failed + 1] = name
    end
  end
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('Play a section through a car radio', -1)

  if done == 0 then
    a11y.abort('Reaper would not add and set up ReaEQ, so there is no radio effect.')
  end
  a11y.remember('radio_beats', answer)
  local message = string.format('%s on the car radio from %s to %s, %s.',
    a11y.plural(done, 'track'), a11y.time_phrase(start), a11y.time_phrase(finish),
    beats == 0 and 'then straight to full sound' or
      string.format('opening up over the last %s', beats == 1 and 'beat' or answer .. ' beats'))
  if #failed > 0 then
    message = message .. ' It could not be added to ' .. a11y.list_phrase(failed) .. '.'
  end
  a11y.speak(message)
end

a11y.run(main)
