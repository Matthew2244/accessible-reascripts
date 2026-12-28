--[[
  @description Throw an echo on one word (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    Echoes just one word or one hit, in time with the song, and lets the
    repeats die away while the singer carries on dry. The end of a line, the
    last hit before the bridge.

    Make a time selection around the word on the selected tracks, then choose
    the echo: an eighth note, a dotted eighth, a quarter or a half note, and
    how loud the first repeat is.

    It makes a new track called Echo throw with the track's name after it,
    using ReaDelay, which comes with REAPER. Your own track is not touched
    apart from the send to it. Throw another word later and it uses the same
    echo track, with one echo length for all of them. Mute that track to hear
    the song without the throws, or delete it to undo them all.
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

local function selected_tracks()
  local list = {}
  for i = 0, reaper.CountSelectedTracks(0) - 1 do
    list[#list + 1] = reaper.GetSelectedTrack(0, i)
  end
  return list
end

local function name_of(track)
  local _, name = reaper.GetTrackName(track)
  return name
end

local NOTES = {
  { name = 'an eighth note', eighths = 1 },
  { name = 'a dotted eighth', eighths = 1.5 },
  { name = 'a quarter note', eighths = 2 },
  { name = 'a half note', eighths = 4 },
}
local GATE, DELAY = 'Throw', 'Echo'
local CLOSED, EDGE = -150, 0.01

local function param_named(track, fx, want)
  for p = 0, reaper.TrackFX_GetNumParams(track, fx) - 1 do
    local _, name = reaper.TrackFX_GetParamName(track, fx, p, '')
    if name == want then return p end
  end
end

--- Set a ReaDelay control by the number it shows.
local function set_shown(track, fx, name, target, slack)
  local p = param_named(track, fx, name)
  if not p then return false end
  local lo, hi = 0, 1
  for _ = 1, 40 do
    local mid = (lo + hi) / 2
    local _, text = reaper.TrackFX_FormatParamValueNormalized(track, fx, p, mid, '')
    if (tonumber((text or ''):match('%-?[%d%.]+')) or -math.huge) < target then lo = mid else hi = mid end
  end
  reaper.TrackFX_SetParamNormalized(track, fx, p, hi)
  local _, text = reaper.TrackFX_GetFormattedParamValue(track, fx, p, '')
  local got = tonumber((text or ''):match('%-?[%d%.]+'))
  return got ~= nil and math.abs(got - target) <= slack
end

local function find_fx(track, name)
  for fx = 0, reaper.TrackFX_GetCount(track) - 1 do
    local _, renamed = reaper.TrackFX_GetNamedConfigParm(track, fx, 'renamed_name')
    if renamed == name then return fx end
  end
end

--- The echo track this one already sends to, if there is one.
local function existing(source)
  for s = 0, reaper.GetTrackNumSends(source, 0) - 1 do
    local to = reaper.GetTrackSendInfo_Value(source, 0, s, 'P_DESTTRACK')
    if to and find_fx(to, GATE) and find_fx(to, DELAY) then return to end
  end
end

local function make(source)
  local index = reaper.CountTracks(0)
  reaper.InsertTrackAtIndex(index, false)
  local bus = reaper.GetTrack(0, index)
  reaper.GetSetMediaTrackInfo_String(bus, 'P_NAME', 'Echo throw ' .. name_of(source), true)
  local gate = reaper.TrackFX_AddByName(bus, 'JS: utility/volume', false, -1)
  local delay = reaper.TrackFX_AddByName(bus, 'ReaDelay (Cockos)', false, -1)
  local ok = gate >= 0 and delay >= 0
  if ok then
    reaper.TrackFX_SetNamedConfigParm(bus, gate, 'renamed_name', GATE)
    reaper.TrackFX_SetNamedConfigParm(bus, delay, 'renamed_name', DELAY)
    -- Only the repeats come out, a little darker each time than the word.
    reaper.TrackFX_SetParamNormalized(bus, delay, param_named(bus, delay, 'Dry') or 1, 0)
    ok = set_shown(bus, delay, '1: Feedback', -7, 0.2) and set_shown(bus, delay, '1: Lowpass', 4500, 60)
      and set_shown(bus, delay, '1: Hipass', 250, 30) and set_shown(bus, delay, '1: Length (time)', 0, 0.01)
    local env = reaper.GetFXEnvelope(bus, gate, 0, true)
    reaper.DeleteEnvelopePointRange(env, -1, math.huge)
    reaper.InsertEnvelopePoint(env, 0, CLOSED, 0, 0, false, true)
    reaper.Envelope_SortPoints(env)
  end
  local send = ok and reaper.CreateTrackSend(source, bus) or -1
  if send < 0 then
    reaper.DeleteTrack(bus)
    return nil
  end
  reaper.SetTrackSendInfo_Value(source, 0, send, 'D_VOL', 1)
  reaper.SetTrackSendInfo_Value(source, 0, send, 'I_SENDMODE', 0)
  return bus
end

local function main()
  local tracks = selected_tracks()
  if #tracks == 0 then a11y.abort('No tracks selected. Select the track with the word on it.') end
  local start, finish = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)
  if finish - start < 0.05 then
    a11y.abort('No time selection. Select the word to echo, then run this again.')
  end
  local note = a11y.pick('How long between echoes?', NOTES, function(n) return n.name end)
  if not note then a11y.abort('Cancelled. Nothing changed.') end
  local answer = a11y.prompt('Throw an echo', 'First repeat, dB below the word:',
    a11y.recall('throw_db', '8'))
  if not answer then a11y.abort('Cancelled. Nothing changed.') end
  local db = tonumber(answer)
  if not db or math.abs(db) > 40 then a11y.abort('That is not a number of dB. Nothing changed.') end
  db = -math.abs(db)

  reaper.Undo_BeginBlock()
  local done, failed = 0, {}
  for _, track in ipairs(tracks) do
    local bus = existing(track) or make(track)
    local gate = bus and find_fx(bus, GATE)
    local env = gate and reaper.GetFXEnvelope(bus, gate, 0, true)
    if env and set_shown(bus, find_fx(bus, DELAY), '1: Length (musical)', note.eighths, 0.02) then
      local from = math.max(0, start - EDGE)
      reaper.DeleteEnvelopePointRange(env, from, finish + EDGE + 0.0001)
      if from < start then reaper.InsertEnvelopePoint(env, from, CLOSED, 0, 0, false, true) end
      reaper.InsertEnvelopePoint(env, start, db, 0, 0, false, true)
      reaper.InsertEnvelopePoint(env, finish, db, 0, 0, false, true)
      reaper.InsertEnvelopePoint(env, finish + EDGE, CLOSED, 0, 0, false, true)
      reaper.Envelope_SortPoints(env)
      done = done + 1
    else
      failed[#failed + 1] = name_of(track)
    end
  end
  reaper.TrackList_AdjustWindows(false)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('Throw an echo on one word', -1)

  if done == 0 then a11y.abort('Reaper would not set up the echo track, so nothing was thrown.') end
  a11y.remember('throw_db', answer)
  local message = string.format('Echo thrown from %s to %s on %s, repeating every %s.',
    a11y.time_phrase(start), a11y.time_phrase(finish), a11y.plural(done, 'track'),
    (note.name:gsub('^an? ', '')))
  if #failed > 0 then
    message = message .. ' It could not be done on ' .. a11y.list_phrase(failed) .. '.'
  end
  a11y.speak(message)
end

a11y.run(main)
