--[[
  @description Even out a voice (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    Rides the level of the selected tracks for you, the way an engineer keeps
    a hand on the singer's fader. Quiet words come up, loud ones come down,
    and between phrases it holds still so the room does not get louder.

    With a time selection it only does that part. You choose how much of the
    unevenness to take out, in percent, and the most it may move, in dB. 50
    percent and 6 dB is gentle. It works on a bass or a horn too.

    It writes on the track's Trim Volume envelope, on top of your fader and
    any volume automation, which stay as they are. It listens to the
    recording itself, before effects and before any earlier ride. So to try
    other numbers, undo first; running it twice adds the two rides together.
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

local RATE = 20

local function main()
  local tracks = selected_tracks()
  if #tracks == 0 then a11y.abort('No tracks selected. Select the voice to even out.') end
  local start, finish, chosen = a11y.span_of(tracks)
  if finish <= start then a11y.abort('There is nothing on the selected tracks.') end

  local answers = a11y.prompt_many('Even out a voice',
    { 'How much to even out (percent)', 'Most it can move (dB)' },
    { a11y.recall('ride_percent', '50'), a11y.recall('ride_range', '6') }, 60)
  if not answers then a11y.abort('Cancelled. Nothing changed.') end
  local percent, range = tonumber(answers[1]), tonumber(answers[2])
  if not percent or percent <= 0 or percent > 100 then
    a11y.abort('Type a percent from 1 to 100. Nothing changed.')
  end
  if not range or range <= 0 or range > 12 then
    a11y.abort('The most it can move is a number of dB up to 12. Nothing changed.')
  end

  reaper.Undo_BeginBlock()
  local done, skipped, up, down = 0, {}, 0, 0
  for _, track in ipairs(tracks) do
    local levels = a11y.track_levels(track, RATE, start, finish)
    local moves = a11y.ride_moves(levels, RATE, percent / 100, range)
    local env = #moves > 1 and a11y.trim_envelope(track)
    if env then
      a11y.add_gain(env, start, moves)
      for _, move in ipairs(moves) do
        up, down = math.max(up, move[2]), math.min(down, move[2])
      end
      done = done + 1
    else
      skipped[#skipped + 1] = name_of(track)
    end
  end
  reaper.TrackList_AdjustWindows(false)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('Even out a voice', -1)

  if done == 0 then a11y.abort('There is no recorded sound there to even out. Nothing changed.') end
  a11y.remember('ride_percent', answers[1])
  a11y.remember('ride_range', answers[2])
  local message = string.format('%s evened out, %s. The most it moved was up %.1f dB and down %.1f dB.',
    a11y.plural(done, 'track'), chosen and 'in the time selection' or 'all the way through', up, -down)
  if #skipped > 0 then
    message = message .. ' No recorded sound on ' .. a11y.list_phrase(skipped) .. '.'
  end
  a11y.speak(message)
end

a11y.run(main)
