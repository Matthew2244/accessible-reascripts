--[[
  @description Add room, plate and slap echo (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    Puts the selected tracks in a space. It makes three return tracks at
    the end of the project, using only plug-ins that come with REAPER:

    Mix Room is short, and makes separate parts sound like they were
    played together. Mix Plate is longer, and is the one you hear as
    reverb. Mix Slap is a single quick echo, timed to the song, that
    makes a dry guitar or voice bigger without washing it out.

    You say how loud each send should be; leave one blank to skip it.
    The returns have their lows and highs trimmed so they stay out of the
    way of the bass and the cymbals. Run it again on other tracks and it
    uses the same three returns rather than making more. One undo step.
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

local RETURNS = {
  { key = 'room', name = 'Mix Room', plugin = 'ReaVerbate (Cockos)', default = '-18',
    set = { ['wet'] = -6, ['dry'] = -150, ['room size'] = 35, ['dampening'] = 60 } },
  { key = 'plate', name = 'Mix Plate', plugin = 'ReaVerbate (Cockos)', default = '-20',
    set = { ['wet'] = -6, ['dry'] = -150, ['room size'] = 75, ['dampening'] = 35 } },
  { key = 'slap', name = 'Mix Slap', plugin = 'ReaDelay (Cockos)', default = '' },
}

--- Set a plug-in control by the number it shows, whatever its own scale is.
-- Every plug-in maps its controls onto 0 to 1 differently, so this looks
-- for the setting that displays the number wanted and reports what it got.
local function set_shown(track, fx, param, target)
  local lo, hi = 0, 1
  for _ = 1, 40 do
    local mid = (lo + hi) / 2
    local _, text = reaper.TrackFX_FormatParamValueNormalized(track, fx, param, mid, '')
    local shown = tonumber((text or ''):match('%-?[%d%.]+'))
    if not shown or (text or ''):lower():find('inf') then shown = -math.huge end
    if shown < target then lo = mid else hi = mid end
  end
  reaper.TrackFX_SetParamNormalized(track, fx, param, hi)
end

local function find_param(track, fx, wanted)
  for p = 0, reaper.TrackFX_GetNumParams(track, fx) - 1 do
    local _, name = reaper.TrackFX_GetParamName(track, fx, p, '')
    if name:lower():find(wanted, 1, true) then return p end
  end
end

local function find_track(name)
  for i = 0, reaper.CountTracks(0) - 1 do
    local track = reaper.GetTrack(0, i)
    local _, found = reaper.GetTrackName(track)
    if found == name then return track end
  end
end

--- The note length that lands closest to a classic slap, about 125 ms.
local function slap_note(bpm)
  local best
  for _, n in ipairs({ { 0.5, 'eighth note' }, { 1 / 3, 'eighth triplet' },
                       { 0.25, 'sixteenth note' }, { 0.125, 'thirty second note' } }) do
    local ms = 60000 / bpm * n[1]
    if not best or math.abs(ms - 125) < math.abs(best.ms - 125) then
      best = { ms = ms, name = n[2] }
    end
  end
  return best
end

--- Trim the return: lows build up into mud, highs draw the ear to it.
local function add_trim(track)
  local fx = reaper.TrackFX_AddByName(track, 'ReaEQ (Cockos)', false, -1)
  if fx < 0 then return false end
  reaper.TrackFX_SetNamedConfigParm(track, fx, 'BANDTYPE0', '4') -- high pass
  reaper.TrackFX_SetNamedConfigParm(track, fx, 'BANDTYPE3', '3') -- low pass
  set_shown(track, fx, 0, 250)
  set_shown(track, fx, 9, 7000)
  return true
end

local function build(spec, tempo)
  local index = reaper.CountTracks(0)
  reaper.InsertTrackAtIndex(index, false)
  local track = reaper.GetTrack(0, index)
  if not track then return nil end
  reaper.GetSetMediaTrackInfo_String(track, 'P_NAME', spec.name, true)
  local fx = reaper.TrackFX_AddByName(track, spec.plugin, false, -1)
  if fx < 0 then
    reaper.DeleteTrack(track)
    return nil
  end
  local note
  if spec.key == 'slap' then
    note = slap_note(tempo)
    for wanted, value in pairs({ ['wet'] = 0, ['dry'] = -150, ['feedback'] = -150 }) do
      local p = find_param(track, fx, wanted)
      if p then set_shown(track, fx, p, value) end
    end
    local ms, musical = find_param(track, fx, 'length (time)'), find_param(track, fx, 'length (musical)')
    if musical then set_shown(track, fx, musical, 0) end
    if ms then set_shown(track, fx, ms, note.ms) end
  else
    for wanted, value in pairs(spec.set) do
      local p = find_param(track, fx, wanted)
      if p then set_shown(track, fx, p, value) end
    end
  end
  add_trim(track)
  return track, note
end

local function has_send(from, to)
  for s = 0, reaper.GetTrackNumSends(from, 0) - 1 do
    if reaper.GetTrackSendInfo_Value(from, 0, s, 'P_DESTTRACK') == to then return s end
  end
end

local function main()
  local sources = {}
  for i = 0, reaper.CountSelectedTracks(0) - 1 do
    sources[#sources + 1] = reaper.GetSelectedTrack(0, i)
  end
  if #sources == 0 then
    a11y.abort('No tracks selected. Select the tracks that should go to the reverbs.')
  end

  local captions, defaults = {}, {}
  for i, spec in ipairs(RETURNS) do
    captions[i] = spec.name .. ' send in dB (blank for none):'
    defaults[i] = a11y.recall('space_' .. spec.key, spec.default)
  end
  local answers = a11y.prompt_many('Add room; plate and slap echo', captions, defaults, 60)
  if not answers then a11y.abort('Cancelled. Nothing changed.') end

  local wanted = 0
  for i, text in ipairs(answers) do
    text = text:gsub('%s', '')
    answers[i] = text
    if text ~= '' then
      local db = tonumber(text)
      if not db or db > 12 then
        a11y.abort(string.format('%s for %s is not a level in dB up to plus 12. Nothing changed.',
                                 text, RETURNS[i].name))
      end
      wanted = wanted + 1
    end
  end
  if wanted == 0 then a11y.abort('All three were blank, so nothing changed.') end

  local tempo = reaper.TimeMap2_GetDividedBpmAtTime(0, reaper.GetCursorPosition())
  local parts, failed = {}, {}
  reaper.Undo_BeginBlock()
  for i, spec in ipairs(RETURNS) do
    local db = tonumber(answers[i])
    if db then
      local track, note = find_track(spec.name), nil
      local made = false
      if not track then
        track, note = build(spec, tempo)
        made = track ~= nil
      end
      if track then
        for _, source in ipairs(sources) do
          if source ~= track then
            local s = has_send(source, track) or reaper.CreateTrackSend(source, track)
            reaper.SetTrackSendInfo_Value(source, 0, s, 'D_VOL', a11y.db_to_gain(db))
            reaper.SetTrackSendInfo_Value(source, 0, s, 'I_SENDMODE', 0)
            reaper.SetTrackSendInfo_Value(source, 0, s, 'I_MIDIFLAGS', 31) -- audio only
          end
        end
        parts[#parts + 1] = string.format('%s at %s dB%s%s', spec.name, answers[i],
          made and '' or ' using the one you had',
          note and string.format(' set to %d milliseconds; one %s', math.floor(note.ms + 0.5), note.name) or '')
        a11y.remember('space_' .. spec.key, answers[i])
      else
        failed[#failed + 1] = spec.name
      end
    end
  end
  reaper.TrackList_AdjustWindows(false)
  reaper.Undo_EndBlock('Add room, plate and slap echo', -1)

  if #parts == 0 then
    a11y.abort('Reaper could not load the plug-ins for ' .. a11y.list_phrase(failed) .. '. Nothing changed.')
  end
  local message = string.format('Sent %s to %s.', a11y.plural(#sources, 'track'),
                                (table.concat(parts, '. ')))
  if #failed > 0 then
    message = message .. ' Could not make ' .. a11y.list_phrase(failed) .. '.'
  end
  a11y.speak(message)
end

a11y.run(main)
