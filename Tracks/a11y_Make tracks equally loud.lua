--[[
  @description Make tracks equally loud (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    Measures how loud each selected track really is, effects and all, then
    sets the faders so they match. A starting balance for a new mix, or a way
    to compare two versions of something fairly.

    It plays each track through silently first, so a long song takes a while.
    Then it tells you the loudest and the quietest, and asks what level to
    put them all at. The number it suggests is the quietest one, so nothing
    gets turned up into clipping.

    With a time selection it measures only that part. Tracks that already
    have volume automation are left alone, and it says which.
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

local WHOLE, SELECTION = 42438, 42439 -- loudness of selected tracks, dry run
local TOP = 12 -- a REAPER fader goes no higher

local function main()
  local tracks = selected_tracks()
  if #tracks < 2 then a11y.abort('Select two or more tracks to match.') end
  local start, finish = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)
  local command = finish - start >= 0.5 and SELECTION or WHOLE

  local measured, left = {}, {}
  for _, track in ipairs(tracks) do
    local env = reaper.GetTrackEnvelopeByName(track, 'Volume')
    if env and reaper.CountEnvelopePoints(env) > 1 then
      left[#left + 1] = name_of(track) .. ' has volume automation'
    else
      reaper.SetOnlyTrackSelected(track)
      local _, stats = reaper.GetSetProjectInfo_String(0, 'RENDER_STATS', tostring(command), false)
      local lufs = tonumber((stats or ''):match('LUFSI:([^;]+)'))
      if lufs and lufs > -70 then
        measured[#measured + 1] = { track = track, name = name_of(track), lufs = lufs }
      else
        left[#left + 1] = name_of(track) .. ' makes no sound there'
      end
    end
  end
  reaper.Main_OnCommand(40297, 0) -- unselect all tracks
  for _, track in ipairs(tracks) do reaper.SetTrackSelected(track, true) end
  local left_out = #left > 0 and ' Left alone: ' .. a11y.list_phrase(left) .. '.' or ''
  if #measured < 2 then a11y.abort('There are not two tracks to match.' .. left_out) end

  table.sort(measured, function(a, b) return a.lufs > b.lufs end)
  local loudest, quietest = measured[1], measured[#measured]
  local answer = a11y.prompt('Make tracks equally loud',
    string.format('Loudest is %s at %.1f LUFS. Quietest is %s at %.1f. Put them all at:',
      (loudest.name:gsub(',', ';')), loudest.lufs, (quietest.name:gsub(',', ';')), quietest.lufs),
    string.format('%.1f', quietest.lufs), 60)
  if not answer then a11y.abort('Cancelled. Nothing changed.') end
  local target = tonumber(answer)
  if not target then a11y.abort('That is not a number of LUFS. Nothing changed.') end
  target = -math.abs(target)

  reaper.Undo_BeginBlock()
  local short = {}
  for _, m in ipairs(measured) do
    local fader = a11y.gain_to_db(reaper.GetMediaTrackInfo_Value(m.track, 'D_VOL')) + target - m.lufs
    if fader > TOP then
      short[#short + 1] = string.format('%s, %.1f dB short', m.name, fader - TOP)
      fader = TOP
    end
    reaper.SetMediaTrackInfo_Value(m.track, 'D_VOL', a11y.db_to_gain(fader))
  end
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('Make tracks equally loud', -1)

  local message = string.format('%s set to %.1f LUFS.', a11y.plural(#measured, 'track'), target)
  if #short > 0 then
    message = message .. ' The fader ran out on ' .. a11y.list_phrase(short) .. '.'
  end
  a11y.speak(message .. left_out)
end

a11y.run(main)
