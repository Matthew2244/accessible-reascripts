--[[
  @description Check a session before you send it (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    Looks through the open project for the things that go wrong when somebody
    else opens it, or when you open it next month: audio files that are
    missing, plug-ins that are missing or offline, instruments that are
    bypassed, MIDI that has nothing to play it, and tracks left muted or
    soloed.

    It can also listen for tracks that have something on them but make no
    sound. REAPER plays through the song silently to do that, so a long
    project takes a while, and it asks you first.

    The full report opens in a box you can read at your own speed. Nothing is
    changed.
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

local LISTEN = 42438 -- Calculate loudness of selected tracks via dry run render

local function name_of(track)
  local number = math.floor(reaper.GetMediaTrackInfo_Value(track, 'IP_TRACKNUMBER'))
  local _, name = reaper.GetSetMediaTrackInfo_String(track, 'P_NAME', '', false)
  return a11y.track_label(number, name)
end

local function file_behind(source)
  while source do
    local parent = reaper.GetMediaSourceParent(source)
    if not parent then break end
    source = parent
  end
  return source and reaper.GetMediaSourceFileName(source, '') or ''
end

--- Does anything on this track, its parents or where it sends to play MIDI?
local function has_player(track, seen)
  seen = seen or {}
  if seen[track] then return false end
  seen[track] = true
  if reaper.TrackFX_GetInstrument(track) >= 0 then return true end
  if reaper.GetMediaTrackInfo_Value(track, 'I_MIDIHWOUT') >= 0 then return true end
  local parent = reaper.GetParentTrack(track)
  if parent and reaper.GetMediaTrackInfo_Value(track, 'B_MAINSEND') == 1 and has_player(parent, seen) then
    return true
  end
  for s = 0, reaper.GetTrackNumSends(track, 0) - 1 do
    local to = reaper.GetTrackSendInfo_Value(track, 0, s, 'P_DESTTRACK')
    if type(to) == 'userdata' and has_player(to, seen) then return true end
  end
  return false
end

--- REAPER keeps a plug-in it cannot find in the chain under its old name,
--- with working-looking controls, but no longer knows which file it is.
local function is_missing(track, fx)
  local ok, ident = reaper.TrackFX_GetNamedConfigParm(track, fx, 'fx_ident')
  return ok and ident == ''
end

--- Tracks with something on them that render to nothing.
local function silent_tracks(tracks)
  local was = {}
  for i = 0, reaper.CountSelectedTracks(0) - 1 do was[#was + 1] = reaper.GetSelectedTrack(0, i) end
  local out = {}
  for _, track in ipairs(tracks) do
    reaper.SetOnlyTrackSelected(track)
    local ok, stats = reaper.GetSetProjectInfo_String(0, 'RENDER_STATS', tostring(LISTEN), false)
    local peak = ok and tonumber(stats:match('PEAK:([^;]+)'))
    if ok and stats ~= '' and (not peak or peak < -90) then out[#out + 1] = name_of(track) end
  end
  reaper.Main_OnCommand(40297, 0)
  for _, track in ipairs(was) do reaper.SetTrackSelected(track, true) end
  return out
end

local function main()
  local total = reaper.CountTracks(0)
  if total == 0 then a11y.abort('This project has no tracks.') end

  local missing, order, found = {}, {}, {}
  local function add(kind, text)
    if not found[kind] then found[kind] = {}; order[#order + 1] = kind end
    table.insert(found[kind], text)
  end
  local sounding = {}

  for t = 0, total - 1 do
    local track = reaper.GetTrack(0, t)
    local label = name_of(track)
    local notes, audio = 0, false
    local explained = false -- already in the report for a reason that makes it silent
    for i = 0, reaper.CountTrackMediaItems(track) - 1 do
      local item = reaper.GetTrackMediaItem(track, i)
      local muted = reaper.GetMediaItemInfo_Value(item, 'B_MUTE') == 1
      for k = 0, reaper.CountTakes(item) - 1 do
        local take = reaper.GetTake(item, k)
        if take then
          if reaper.TakeIsMIDI(take) then
            local _, n = reaper.MIDI_CountEvts(take)
            if not muted then notes = notes + n end
          else
            audio = audio or not muted
            local file = file_behind(reaper.GetMediaItemTake_Source(take))
            if file ~= '' and not missing[file] and not reaper.file_exists(file) then
              missing[file] = true
              explained = true
              add('Missing audio', a11y.basename(file) .. ', on ' .. label)
            end
          end
        end
      end
    end

    local instrument = reaper.TrackFX_GetInstrument(track)
    for fx = 0, reaper.TrackFX_GetCount(track) - 1 do
      local _, plugin = reaper.TrackFX_GetFXName(track, fx, '')
      if reaper.TrackFX_GetOffline(track, fx) then
        add('Offline plug-ins', plugin .. ', on ' .. label)
      elseif is_missing(track, fx) then
        add('Missing plug-ins', plugin .. ', on ' .. label)
      elseif fx == instrument and not reaper.TrackFX_GetEnabled(track, fx) then
        add('Bypassed instruments', plugin .. ', on ' .. label)
        explained = true
      end
    end
    if notes > 0 and not has_player(track) then
      add('MIDI with nothing to play it', label)
      explained = true
    end
    local muted = reaper.GetMediaTrackInfo_Value(track, 'B_MUTE') == 1
    if muted then add('Muted tracks', label) end
    if reaper.GetMediaTrackInfo_Value(track, 'I_SOLO') > 0 then add('Soloed tracks', label) end
    if (notes > 0 or audio) and not muted and not explained then sounding[#sounding + 1] = track end
  end

  local listened = false
  if #sounding > 0 and a11y.confirm('Check a session',
      string.format('Listen for silent tracks too? That is %s, and each one takes a moment. ' ..
                    'No checks everything else.', a11y.plural(#sounding, 'track'))) then
    listened = true
    for _, label in ipairs(silent_tracks(sounding)) do add('Tracks that make no sound', label) end
  end

  local lines, count = {}, 0
  for _, kind in ipairs(order) do
    lines[#lines + 1] = kind .. ':'
    for _, text in ipairs(found[kind]) do lines[#lines + 1] = text; count = count + 1 end
    lines[#lines + 1] = ''
  end
  local checked = a11y.plural(total, 'track') .. ' checked' ..
    (listened and ', and listened to.' or '. It did not listen for silent tracks.')
  if count == 0 then
    a11y.speak('No problems found. ' .. checked)
    return
  end
  local head = a11y.plural(count, 'thing') .. ' to look at. '
  reaper.ShowMessageBox(head .. checked .. '\n\n' .. table.concat(lines, '\n'),
    'Check a session before you send it', 0)
  a11y.speak(head .. a11y.list_phrase(order) .. '.')
end

a11y.run(main)
