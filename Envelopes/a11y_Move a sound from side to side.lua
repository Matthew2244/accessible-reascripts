--[[
  @description Move a sound from side to side (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    Walks the selected tracks from one place to another across the time
    selection. Footsteps crossing a stage, a car going by, a voice coming in
    from the left and stopping in the middle.

    Type where it starts and where it ends, the way you would say it: L60,
    R100, or C for the center. A plain number works too, with minus for
    left, so -60 is the same as L60.

    After the time selection it stays where it ended, until the next pan
    change you already had. It writes on the track's Pan envelope. If the
    track had no pan envelope, everything before the move stays where the
    pan knob had it.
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

local TOGGLE_PAN = 40407 -- Track: Toggle track pan envelope visible

--- 'L60', '60 left', '-60', 'C' or 'center' to -1..1, right is positive.
local function parse(text)
  local s = (text or ''):lower():gsub('[%s%%]', '')
  if s == 'c' or s == 'center' or s == 'centre' then return 0 end
  local n = tonumber(s:match('%-?%d+%.?%d*'))
  if not n then return nil end
  local letters = s:gsub('[%d%.%-]', '')
  if letters == 'l' or letters == 'left' then n = -math.abs(n)
  elseif letters == 'r' or letters == 'right' then n = math.abs(n)
  elseif letters ~= '' then return nil end
  if math.abs(n) > 100 then return nil end
  return n / 100
end

local function said(pan)
  local n = math.floor(math.abs(pan) * 100 + 0.5)
  if n == 0 then return 'the center' end
  return string.format('%d percent %s', n, pan < 0 and 'left' or 'right')
end

local function select_only(list)
  reaper.Main_OnCommand(40297, 0) -- unselect all tracks
  for _, track in ipairs(list) do reaper.SetTrackSelected(track, true) end
end

--- The track's pan envelope, made at the pan knob's position if need be.
local function pan_envelope(track)
  local env = reaper.GetTrackEnvelopeByName(track, 'Pan')
  local _, active = '', '1'
  if env then _, active = reaper.GetSetEnvelopeInfo_String(env, 'ACTIVE', '', false) end
  if env and active == '1' and reaper.CountEnvelopePoints(env) > 0 then return env end
  local knob = reaper.GetMediaTrackInfo_Value(track, 'D_PAN')
  if not env then
    select_only({ track })
    reaper.Main_OnCommand(TOGGLE_PAN, 0)
    env = reaper.GetTrackEnvelopeByName(track, 'Pan')
  end
  if not env then return nil end
  reaper.GetSetEnvelopeInfo_String(env, 'ACTIVE', '1', true)
  -- The envelope stores left as positive, the opposite of the knob.
  reaper.DeleteEnvelopePointRange(env, -1, math.huge)
  reaper.InsertEnvelopePoint(env, 0, -knob, 0, 0, false, true)
  reaper.Envelope_SortPoints(env)
  return env
end

local function main()
  local tracks = {}
  for i = 0, reaper.CountSelectedTracks(0) - 1 do
    tracks[#tracks + 1] = reaper.GetSelectedTrack(0, i)
  end
  if #tracks == 0 then a11y.abort('No tracks selected. Select the tracks to move.') end
  local start, finish = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)
  if finish - start < 0.05 then
    a11y.abort('No time selection. Select the stretch it should move over, then run this again.')
  end

  local answers = a11y.prompt_many('Move from side to side',
    { 'Starts at (L60 or R60 or C)', 'Ends at' },
    { a11y.recall('move_from', 'L100'), a11y.recall('move_to', 'R100') }, 60)
  if not answers then a11y.abort('Cancelled. Nothing changed.') end
  local from, to = parse(answers[1]), parse(answers[2])
  if not from or not to then
    a11y.abort('Type a side and a number up to 100, such as L60 or R100, or C for center. Nothing changed.')
  end

  reaper.Undo_BeginBlock()
  local done, failed = 0, {}
  for _, track in ipairs(tracks) do
    local env = pan_envelope(track)
    if env then
      local before = math.max(0, start - 0.02)
      local _, was = reaper.Envelope_Evaluate(env, before, 0, 0)
      reaper.DeleteEnvelopePointRange(env, before, finish + 0.0001)
      if before < start then reaper.InsertEnvelopePoint(env, before, was, 0, 0, false, true) end
      reaper.InsertEnvelopePoint(env, start, -from, 0, 0, false, true)
      -- Square shape after the end, so it waits there instead of drifting
      -- toward the next point.
      reaper.InsertEnvelopePoint(env, finish, -to, 1, 0, false, true)
      reaper.Envelope_SortPoints(env)
      done = done + 1
    else
      local _, name = reaper.GetTrackName(track)
      failed[#failed + 1] = name
    end
  end
  select_only(tracks)
  reaper.TrackList_AdjustWindows(false)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('Move a sound from side to side', -1)

  if done == 0 then a11y.abort('Reaper would not make a pan envelope, so nothing moved.') end
  a11y.remember('move_from', answers[1])
  a11y.remember('move_to', answers[2])
  local message = string.format('%s moving from %s to %s, between %s and %s.',
    a11y.plural(done, 'track'), said(from), said(to),
    a11y.time_phrase(start), a11y.time_phrase(finish))
  if #failed > 0 then
    message = message .. ' It could not be done on ' .. a11y.list_phrase(failed) .. '.'
  end
  a11y.speak(message)
end

a11y.run(main)
