--[[
  @description Turn mics down when nobody is on them (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    For a live recording, a panel or a choir with a mic each. Turns every
    selected track down while nobody is singing or talking into that mic, so
    the open mics stop adding up to hiss and band spill.

    You choose how far down, in dB, and how close to the singer's own level
    something has to be to count as them. Lower that number if other people
    in the room keep opening the mic, raise it if quiet words get lost.

    It opens just before each phrase and closes slowly after it, so the first
    letter and the last breath stay. Nothing is cut. It writes on the Trim
    Volume envelope, on top of your faders and any volume automation. With a
    time selection it only does that part.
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

local RATE = 40
local LEAD, TAIL, PAUSE = 0.12, 0.5, 0.8

local function main()
  local tracks = selected_tracks()
  if #tracks == 0 then a11y.abort('No tracks selected. Select the mics to clean up.') end
  local start, finish = a11y.span_of(tracks)
  if finish <= start then a11y.abort('There is nothing on the selected tracks.') end

  local answers = a11y.prompt_many('Turn mics down when nobody is on them',
    { 'dB to turn down', 'Counts as them within (dB)' },
    { a11y.recall('mics_db', '12'), a11y.recall('mics_within', '20') }, 60)
  if not answers then a11y.abort('Cancelled. Nothing changed.') end
  local db, within = tonumber(answers[1]), tonumber(answers[2])
  if not db or db == 0 or math.abs(db) > 100 then
    a11y.abort('That is not a number of dB to turn down. Nothing changed.')
  end
  if not within or within <= 0 or within > 60 then
    a11y.abort('The second number is a number of dB up to 60. Nothing changed.')
  end
  db = -math.abs(db)

  reaper.Undo_BeginBlock()
  local done, skipped, lines = 0, {}, {}
  for _, track in ipairs(tracks) do
    local levels = a11y.track_levels(track, RATE, start, finish)
    local level = a11y.working_level(levels)
    local spans = level and a11y.spans(levels, RATE,
      { threshold_db = level - within, min_sound = 0.08, min_gap = PAUSE }) or {}
    local env = #spans > 0 and a11y.trim_envelope(track)
    if env then
      a11y.add_gain(env, start, a11y.span_moves(spans, finish - start, 0, db, LEAD, TAIL))
      local open = 0
      for _, span in ipairs(spans) do open = open + span.stop - span.start end
      lines[#lines + 1] = string.format('%s open %d percent of the time', name_of(track),
        math.floor(100 * open / (finish - start) + 0.5))
      done = done + 1
    else
      skipped[#skipped + 1] = name_of(track)
    end
  end
  reaper.TrackList_AdjustWindows(false)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('Turn mics down when nobody is on them', -1)

  if done == 0 then a11y.abort('There is no recorded sound there. Nothing changed.') end
  a11y.remember('mics_db', answers[1])
  a11y.remember('mics_within', answers[2])
  local message = string.format('%s turned down %g dB between phrases.', a11y.plural(done, 'track'), -db)
  if done <= 6 then message = message .. ' ' .. table.concat(lines, '. ') .. '.' end
  if #skipped > 0 then
    message = message .. ' No recorded sound on ' .. a11y.list_phrase(skipped) .. '.'
  end
  a11y.speak(message)
end

a11y.run(main)
