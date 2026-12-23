--[[
  @description Make a backwards swell into the cursor (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    Turns a chord, a word or a cymbal from your own song into a backwards
    swell that ends exactly at the edit cursor. Because the sound comes from
    the song, it is already in the right key.

    Select one audio item. With a time selection over part of it, that part
    is used. Otherwise it uses the first half second of the item. Put the
    edit cursor on the beat the swell should lead into, then run this and
    say how long the swell should be.

    The sound goes through a long reverb, and then the whole thing is turned
    around, so it grows out of nothing and stops on the beat. It is printed
    as a new audio file on a track called Backwards swells. The item you
    picked is not changed.

    MIDI items have no audio to turn around, so render or freeze those first.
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

local TRACK_NAME = 'Backwards swells'
local GRAB = 0.5

local function find_track(name)
  for i = 0, reaper.CountTracks(0) - 1 do
    local track = reaper.GetTrack(0, i)
    local _, found = reaper.GetTrackName(track)
    if found == name then return track end
  end
end

local function set_param(track, fx, wanted, value)
  for p = 0, reaper.TrackFX_GetNumParams(track, fx) - 1 do
    local _, name = reaper.TrackFX_GetParamName(track, fx, p, '')
    if name:lower():find(wanted, 1, true) then
      reaper.TrackFX_SetParamNormalized(track, fx, p, value)
      return
    end
  end
end

--- Loudest sample in a take, or nil if REAPER cannot read it.
local function peak_of(take, length)
  local accessor = reaper.CreateTakeAudioAccessor(take)
  if not accessor then return nil end
  local rate, block, peak = 48000, 4096, 0
  local buffer = reaper.new_array(block * 2)
  for n = 0, math.floor(length * rate / block) do
    buffer.clear()
    if reaper.GetAudioAccessorSamples(accessor, rate, 2, n * block / rate, block, buffer) > 0 then
      for _, v in ipairs(buffer.table()) do
        v = math.abs(v)
        if v > peak then peak = v end
      end
    end
  end
  reaper.DestroyAudioAccessor(accessor)
  return peak
end

local function main()
  if reaper.CountSelectedMediaItems(0) ~= 1 then
    a11y.abort('Select one audio item to make the swell from, and put the edit ' ..
               'cursor where the swell should end.')
  end
  local item = reaper.GetSelectedMediaItem(0, 0)
  local take = reaper.GetActiveTake(item)
  if not take or reaper.TakeIsMIDI(take) then
    a11y.abort('That item has no audio in it. Render or freeze it first, then use the audio.')
  end

  local cursor = reaper.GetCursorPosition()
  local item_start = reaper.GetMediaItemInfo_Value(item, 'D_POSITION')
  local item_end = item_start + reaper.GetMediaItemInfo_Value(item, 'D_LENGTH')
  local from, to = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)
  from, to = math.max(from, item_start), math.min(to, item_end)
  if to - from < 0.02 then from, to = item_start, math.min(item_start + GRAB, item_end) end

  local answer = a11y.prompt('Backwards swell',
    string.format('Seconds long, ending at %s:', a11y.time_phrase(cursor)),
    a11y.recall('swell_seconds', '2'))
  if not answer then a11y.abort('Cancelled. Nothing changed.') end
  local length = tonumber(answer)
  if not length or length < 0.2 or length > 20 then
    a11y.abort('That is not a length between 0.2 and 20 seconds. Nothing changed.')
  end
  if length > cursor then
    a11y.abort('There is not enough song before the cursor for a swell that long. Nothing changed.')
  end

  local ok, chunk = reaper.GetItemStateChunk(item, '', false)
  if not ok then a11y.abort('Reaper would not copy that item. Nothing changed.') end
  chunk = chunk:gsub('\nI?GUID {[^}]+}', '')

  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)
  local track = find_track(TRACK_NAME)
  local made_track = not track
  if made_track then
    reaper.InsertTrackAtIndex(reaper.CountTracks(0), false)
    track = reaper.GetTrack(0, reaper.CountTracks(0) - 1)
    reaper.GetSetMediaTrackInfo_String(track, 'P_NAME', TRACK_NAME, true)
  end
  -- The reverb is printed on a track of its own, so anything already on the
  -- swells track is not printed along with it.
  reaper.InsertTrackAtIndex(reaper.CountTracks(0), false)
  local work = reaper.GetTrack(0, reaper.CountTracks(0) - 1)
  local copy = reaper.AddMediaItemToTrack(work)

  local function give_up(why)
    reaper.DeleteTrack(work)
    if made_track then reaper.DeleteTrack(track) end
    reaper.SelectAllMediaItems(0, false)
    reaper.SetMediaItemSelected(item, true)
    reaper.PreventUIRefresh(-1)
    reaper.UpdateArrange()
    reaper.Undo_EndBlock('Make a backwards swell', -1)
    a11y.abort(why)
  end

  local fx = reaper.TrackFX_AddByName(work, 'ReaVerbate (Cockos)', false, -1)
  if fx < 0 then give_up('Reaper could not load ReaVerbate, so there is no swell.') end
  set_param(work, fx, 'room size', 0.9)
  set_param(work, fx, 'dampening', 0.4)

  reaper.SetItemStateChunk(copy, chunk, false)
  reaper.SelectAllMediaItems(0, false)
  -- Cut the copy down to the part wanted, then lengthen it with silence for
  -- the reverb to ring into.
  local tail = reaper.SplitMediaItem(copy, to)
  if tail then reaper.DeleteTrackMediaItem(work, tail) end
  local head = reaper.SplitMediaItem(copy, from)
  if head then
    reaper.DeleteTrackMediaItem(work, copy)
    copy = head
  end
  reaper.SetMediaItemInfo_Value(copy, 'D_FADEINLEN', 0.003)
  reaper.SetMediaItemInfo_Value(copy, 'D_FADEOUTLEN', math.min(0.05, (to - from) / 2))
  for _, key in ipairs({ 'D_FADEINLEN_AUTO', 'D_FADEOUTLEN_AUTO', 'B_MUTE', 'I_GROUPID', 'D_SNAPOFFSET', 'C_LOCK' }) do
    reaper.SetMediaItemInfo_Value(copy, key, 0)
  end
  reaper.SetMediaItemSelected(copy, true)
  -- Print the trimmed sound first, so that lengthening the item adds silence
  -- instead of uncovering the rest of the recording.
  reaper.TrackFX_SetEnabled(work, fx, false)
  local function print_fx()
    local before = reaper.CountTakes(copy)
    reaper.Main_OnCommand(40209, 0) -- Apply track/take FX to items as new take
    if reaper.CountTakes(copy) <= before then return false end
    reaper.Main_OnCommand(40131, 0) -- Crop to active take in items
    return true
  end
  if not print_fx() then give_up('Reaper could not print the sound, so there is no swell.') end
  reaper.SetMediaItemInfo_Value(copy, 'B_LOOPSRC', 0)
  reaper.SetMediaItemInfo_Value(copy, 'D_FADEINLEN', 0)
  reaper.SetMediaItemInfo_Value(copy, 'D_FADEOUTLEN', 0)
  reaper.SetMediaItemLength(copy, length, false)
  reaper.TrackFX_SetEnabled(work, fx, true)
  if not print_fx() then give_up('Reaper could not print the reverb, so there is no swell.') end

  local peak = peak_of(reaper.GetActiveTake(copy), length)
  if not peak or peak < 0.0001 then
    give_up('That part of the item is silent, so there is nothing to turn around.')
  end
  reaper.Main_OnCommand(41051, 0) -- Toggle take reverse
  local new_take = reaper.GetActiveTake(copy)
  reaper.GetSetMediaItemTakeInfo_String(new_take, 'P_NAME',
    'Backwards swell from ' .. a11y.basename(reaper.GetTakeName(take), true), true)
  reaper.SetMediaItemInfo_Value(copy, 'D_VOL', math.min(a11y.db_to_gain(-6) / peak, a11y.db_to_gain(40)))
  reaper.MoveMediaItemToTrack(copy, track)
  reaper.SetMediaItemInfo_Value(copy, 'D_POSITION', cursor - length)
  reaper.SetMediaItemInfo_Value(copy, 'D_LENGTH', length)
  reaper.SetMediaItemInfo_Value(copy, 'D_FADEINLEN', length * 0.4)
  reaper.SetMediaItemInfo_Value(copy, 'D_FADEOUTLEN', 0.012)
  reaper.DeleteTrack(work)
  reaper.SetEditCurPos(cursor, false, false)
  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('Make a backwards swell', -1)

  a11y.remember('swell_seconds', answer)
  a11y.speak(string.format('Backwards swell from %s to %s, peaking at minus 6 dB, on track %s. ' ..
    'It is selected.', a11y.time_phrase(cursor - length), a11y.time_phrase(cursor),
    a11y.track_label(math.floor(reaper.GetMediaTrackInfo_Value(track, 'IP_TRACKNUMBER')), TRACK_NAME)))
end

a11y.run(main)
