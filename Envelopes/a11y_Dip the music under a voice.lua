--[[
  @description Dip the music under a voice (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    Brings the selected tracks down a little whenever somebody is talking or
    singing on another track, and back up when they stop. For a podcast, a
    video with narration, or a band that covers the singer.

    Select the music, then type the name or number of the voice track and how
    many dB to come down. 3 dB is enough to make room without anybody hearing
    it move. With a time selection it only does that part.

    The music starts down just before each phrase and comes back slowly after
    it. Short pauses do not bring it back up. It writes on the Trim Volume
    envelope, on top of your faders and any volume automation, so you can
    hear and change every move. Run it twice and it dips twice as far.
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
local LEAD, TAIL, PAUSE = 0.25, 0.8, 1.2

--- A track from what was typed: its number, or a search on names.
local function find_track(query)
  local number = tonumber(query)
  if number and reaper.GetTrack(0, number - 1) then return reaper.GetTrack(0, number - 1) end
  local all = {}
  for i = 0, reaper.CountTracks(0) - 1 do all[#all + 1] = reaper.GetTrack(0, i) end
  local hits = a11y.filter(query, all, name_of)
  if #hits == 0 then a11y.abort('No track called ' .. query .. '. Nothing changed.') end
  return (a11y.pick('Which voice?', hits, name_of))
end

local function main()
  local tracks = selected_tracks()
  if #tracks == 0 then
    a11y.abort('No tracks selected. Select the music, not the voice, then run this again.')
  end
  local answers = a11y.prompt_many('Dip the music under a voice',
    { 'Voice track (name or number)', 'dB to come down' },
    { a11y.recall('dip_voice', ''), a11y.recall('dip_db', '3') }, 60)
  if not answers then a11y.abort('Cancelled. Nothing changed.') end
  local query = answers[1]:gsub('^%s+', ''):gsub('%s+$', '')
  local db = tonumber(answers[2])
  if query == '' then a11y.abort('No voice track was typed. Nothing changed.') end
  if not db or db == 0 or math.abs(db) > 60 then
    a11y.abort('That is not a number of dB. Nothing changed.')
  end
  db = -math.abs(db)
  local voice = find_track(query)
  if not voice then a11y.abort('Cancelled. Nothing changed.') end
  for _, track in ipairs(tracks) do
    if track == voice then
      a11y.abort(name_of(voice) .. ' is one of the selected tracks, so it would dip itself. ' ..
                 'Select just the music. Nothing changed.')
    end
  end

  local start, finish = a11y.span_of({ voice })
  local levels = a11y.track_levels(voice, RATE, start, finish)
  local _, gate = a11y.working_level(levels)
  if not gate then a11y.abort('There is no recorded sound on ' .. name_of(voice) .. ' there. Nothing changed.') end
  local spans = a11y.spans(levels, RATE, { threshold_db = gate, min_sound = 0.12, min_gap = PAUSE })
  if #spans == 0 then a11y.abort('No phrases found on ' .. name_of(voice) .. '. Nothing changed.') end
  -- Without a time selection there is room around the voice's items for the
  -- first dip to start early and the last one to come back.
  local _, _, chosen = a11y.span_of({ voice })
  if not chosen then
    local shift = math.min(start, LEAD)
    start = start - shift
    finish = finish + TAIL + 0.05
    for _, span in ipairs(spans) do
      span.start, span.stop = span.start + shift, span.stop + shift
    end
  end
  local moves = a11y.span_moves(spans, finish - start, db, 0, LEAD, TAIL)

  reaper.Undo_BeginBlock()
  local done, failed = 0, {}
  for _, track in ipairs(tracks) do
    local env = a11y.trim_envelope(track)
    if env then
      a11y.add_gain(env, start, moves)
      done = done + 1
    else
      failed[#failed + 1] = name_of(track)
    end
  end
  reaper.TrackList_AdjustWindows(false)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('Dip the music under a voice', -1)

  if done == 0 then a11y.abort('Reaper would not make a trim volume envelope, so nothing changed.') end
  a11y.remember('dip_voice', query)
  a11y.remember('dip_db', answers[2])
  local message = string.format('%s down %g dB under %s, in %s. The first is at %s.',
    a11y.plural(done, 'track'), -db, name_of(voice), a11y.plural(#spans, 'place'),
    a11y.time_phrase(start + spans[1].start))
  if #failed > 0 then
    message = message .. ' It could not be done on ' .. a11y.list_phrase(failed) .. '.'
  end
  a11y.speak(message)
end

a11y.run(main)
