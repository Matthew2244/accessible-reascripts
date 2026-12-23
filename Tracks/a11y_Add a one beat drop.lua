--[[
  @description Add a one beat drop (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    The moment where the band stops for a beat and everything comes back
    in. Select the tracks that should stop, put the edit cursor where the
    silence should start, run this, and say how many beats it lasts.

    Leave a vocal or a pickup unselected and it is heard on its own
    through the gap. Reverbs on other tracks ring over it, too.

    It adds one volume plug-in, named One beat drop, at the end of each
    selected track and automates that, so your faders and any volume
    automation you have are untouched. Run it again somewhere else in the
    song and it adds another drop to the same plug-in. Delete the plug-in
    and the drop is gone. One undo step.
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

local FX_NAME = 'One beat drop'
local SILENT_DB = -150
-- Long enough not to click, short enough to still sound like a stop.
local FADE_OUT = 0.022
local FADE_IN = 0.008

local function find_or_add(track)
  for fx = 0, reaper.TrackFX_GetCount(track) - 1 do
    local _, renamed = reaper.TrackFX_GetNamedConfigParm(track, fx, 'renamed_name')
    if renamed == FX_NAME then return fx, false end
  end
  local fx = reaper.TrackFX_AddByName(track, 'JS: utility/volume', false, -1)
  if fx < 0 then return nil end
  reaper.TrackFX_SetNamedConfigParm(track, fx, 'renamed_name', FX_NAME)
  -- This plug-in loads at plus 6 dB, not at zero.
  reaper.TrackFX_SetParam(track, fx, 0, 0)
  return fx, true
end

--- What the envelope is doing at a time, so a second drop starts and ends
--- where the first one left things rather than assuming 0 dB.
local function value_at(env, time)
  local _, value = reaper.Envelope_Evaluate(env, time, 0, 0)
  return value
end

local function main()
  local count = reaper.CountSelectedTracks(0)
  if count == 0 then
    a11y.abort('No tracks selected. Select the tracks that should stop playing, ' ..
               'then put the edit cursor where the silence starts.')
  end

  local start = reaper.GetCursorPosition()
  local answer = a11y.prompt('Add a drop',
    string.format('Beats of silence from the cursor at %s:', a11y.time_phrase(start)),
    a11y.recall('drop_beats', '1'))
  if not answer then a11y.abort('Cancelled. Nothing changed.') end
  local beats = tonumber(answer)
  if not beats or beats <= 0 or beats > 64 then
    a11y.abort('That is not a number of beats between 0 and 64. Nothing changed.')
  end

  local from = reaper.TimeMap2_timeToQN(0, start)
  local _, _, _, _, denominator = reaper.TimeMap_GetMeasureInfo(0,
    ({ reaper.TimeMap2_timeToBeats(0, start) })[2])
  -- A beat is the bottom number of the time signature, so in 6/8 it is an
  -- eighth note, which is what someone counting along means by it.
  local finish = reaper.TimeMap2_QNToTime(0, from + beats * 4 / (denominator or 4))
  if finish - start <= FADE_OUT + FADE_IN then
    a11y.abort('That is too short to hear as a drop. Nothing changed.')
  end

  reaper.Undo_BeginBlock()
  local done, failed = 0, {}
  for i = 0, count - 1 do
    local track = reaper.GetSelectedTrack(0, i)
    local fx = find_or_add(track)
    local env = fx and reaper.GetFXEnvelope(track, fx, 0, true)
    if env then
      local fade_start = math.max(0, start - FADE_OUT)
      local before, after = value_at(env, fade_start), value_at(env, finish)
      reaper.DeleteEnvelopePointRange(env, fade_start, finish + 0.0001)
      reaper.InsertEnvelopePoint(env, fade_start, before, 0, 0, false, true)
      reaper.InsertEnvelopePoint(env, start, SILENT_DB, 0, 0, false, true)
      reaper.InsertEnvelopePoint(env, finish - FADE_IN, SILENT_DB, 0, 0, false, true)
      reaper.InsertEnvelopePoint(env, finish, after, 0, 0, false, true)
      reaper.Envelope_SortPoints(env)
      done = done + 1
    else
      local _, name = reaper.GetTrackName(track)
      failed[#failed + 1] = name
    end
  end
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('Add a drop', -1)
  a11y.remember('drop_beats', answer)

  if done == 0 then
    a11y.abort('Reaper would not add the volume plug-in, so there is no drop.')
  end
  local message = string.format('%s of silence at %s, on %s.',
    beats == 1 and 'One beat' or answer .. ' beats', a11y.time_phrase(start),
    a11y.plural(done, 'track'))
  if #failed > 0 then
    message = message .. ' It could not be added to ' .. a11y.list_phrase(failed) .. '.'
  end
  a11y.speak(message)
end

a11y.run(main)
