--[[
  @description Turn tracks up or down for a section (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    Makes the selected tracks louder or softer for the length of the time
    selection, by the number of decibels you type. The piano up a little
    while the singer is singing, the pads down in the bridge.

    You also choose how long the change takes, in seconds. It fades in just
    before the time selection and fades out just after it, so the whole
    section is at the new level.

    It writes on the track's Trim Volume envelope, which REAPER adds on top
    of the fader and the Volume envelope. Your faders and any volume
    automation you already have stay exactly as they are.

    Run it again on the same section and the change adds up: 2 and then 1
    makes 3 dB. Type the opposite number to take it back.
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

local ENV_NAME = 'Trim Volume'
local TOGGLE_TRIM = 42020 -- Track: Toggle track trim volume envelope visible
local MOST_UP, MOST_DOWN = 12, -60
-- Shorter than this and the change can click.
local SHORTEST = 0.005

local function selected_tracks()
  local list = {}
  for i = 0, reaper.CountSelectedTracks(0) - 1 do
    list[#list + 1] = reaper.GetSelectedTrack(0, i)
  end
  return list
end

local function select_only(list)
  reaper.Main_OnCommand(40297, 0) -- unselect all tracks
  for _, track in ipairs(list) do reaper.SetTrackSelected(track, true) end
end

--- The track's trim envelope, made if it is not there yet.
local function trim_envelope(track)
  local env = reaper.GetTrackEnvelopeByName(track, ENV_NAME)
  if not env then
    select_only({ track })
    reaper.Main_OnCommand(TOGGLE_TRIM, 0)
    env = reaper.GetTrackEnvelopeByName(track, ENV_NAME)
  end
  if env then reaper.GetSetEnvelopeInfo_String(env, 'ACTIVE', '1', true) end
  return env
end

--- Change the level between start and finish by gain, on top of what is there.
local function change(env, start, finish, fade, gain)
  local mode = reaper.GetEnvelopeScalingMode(env)
  local function at(time)
    local _, value = reaper.Envelope_Evaluate(env, time, 0, 0)
    return reaper.ScaleFromEnvelopeMode(mode, value)
  end
  local function add(time, level)
    reaper.InsertEnvelopePoint(env, time, reaper.ScaleToEnvelopeMode(mode, level), 0, 0, false, true)
  end

  local from, to = math.max(0, start - fade), finish + fade
  local level_from, level_start = at(from), at(start)
  local level_finish, level_to = at(finish), at(to)

  -- Points already inside the section move by the same amount.
  local inside = {}
  for i = 0, reaper.CountEnvelopePoints(env) - 1 do
    local _, time, value, shape, tension = reaper.GetEnvelopePoint(env, i)
    if time > start and time < finish then
      inside[#inside + 1] = { time, reaper.ScaleFromEnvelopeMode(mode, value) * gain, shape, tension }
    end
  end
  reaper.DeleteEnvelopePointRange(env, from, to + 0.0001)
  if from < start then add(from, level_from) end
  add(start, level_start * gain)
  for _, p in ipairs(inside) do
    reaper.InsertEnvelopePoint(env, p[1], reaper.ScaleToEnvelopeMode(mode, p[2]), p[3], p[4], false, true)
  end
  add(finish, level_finish * gain)
  add(to, level_to)
  reaper.Envelope_SortPoints(env)
end

local function main()
  local tracks = selected_tracks()
  if #tracks == 0 then
    a11y.abort('No tracks selected. Select the tracks to turn up or down.')
  end
  local start, finish = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)
  if finish - start < 0.05 then
    a11y.abort('No time selection. Select the part of the song to change, then run this again.')
  end

  local answers = a11y.prompt_many('Turn tracks up or down',
    { 'dB (such as 2 or -3)', 'Seconds to get there' },
    { a11y.recall('section_db', '2'), a11y.recall('section_fade', '0.3') }, 60)
  if not answers then a11y.abort('Cancelled. Nothing changed.') end
  local db, fade = tonumber(answers[1]), tonumber(answers[2])
  if not db or db == 0 then
    a11y.abort('That is not a number of dB. Nothing changed.')
  end
  if db > MOST_UP or db < MOST_DOWN then
    a11y.abort(string.format('Type a number from %d to %d. Nothing changed.', MOST_DOWN, MOST_UP))
  end
  if not fade or fade < 0 then
    a11y.abort('That is not a number of seconds. Nothing changed.')
  end

  reaper.Undo_BeginBlock()
  local done, failed = 0, {}
  for _, track in ipairs(tracks) do
    local env = trim_envelope(track)
    if env then
      change(env, start, finish, math.max(fade, SHORTEST), a11y.db_to_gain(db))
      done = done + 1
    else
      local _, name = reaper.GetTrackName(track)
      failed[#failed + 1] = name
    end
  end
  select_only(tracks)
  reaper.TrackList_AdjustWindows(false)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('Turn tracks up or down for a section', -1)

  if done == 0 then
    a11y.abort('Reaper would not make a trim volume envelope, so nothing changed.')
  end
  a11y.remember('section_db', answers[1])
  a11y.remember('section_fade', answers[2])
  local message = string.format('%s %s %g dB from %s to %s.', a11y.plural(done, 'track'),
    db > 0 and 'up' or 'down', math.abs(db), a11y.time_phrase(start), a11y.time_phrase(finish))
  if #failed > 0 then
    message = message .. ' It could not be done on ' .. a11y.list_phrase(failed) .. '.'
  end
  a11y.speak(message)
end

a11y.run(main)
