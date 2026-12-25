--[[
  @description Check a MIDI part against an instrument's range (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    Tells you whether a real player could play the part. Select the MIDI
    items, type an instrument such as "tenor sax" or "viola", and hear how
    many notes are too high or too low, and what and where the first few
    are, by bar and beat.

    It knows the usual brass, saxes, woodwinds, strings, guitars and
    voices. The ranges are what a good player can be asked for, not the
    very top of what a soloist can reach, and they are the pitches you
    hear, not the transposed ones on a horn player's page.

    Some instrument plugins sound an octave away from the note you send
    them. If the numbers look an octave off from what you hear, that is why.
    Middle C is C 4, the way REAPER names it.

    This script only reads. It changes nothing.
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

local INSTRUMENTS = {
  { 'Trumpet', 52, 82 }, { 'Flugelhorn', 52, 79 }, { 'French horn', 35, 77 },
  { 'Trombone', 40, 70 }, { 'Bass trombone', 34, 67 }, { 'Tuba', 28, 65 },
  { 'Soprano sax', 56, 88 }, { 'Alto sax', 49, 81 }, { 'Tenor sax', 44, 76 },
  { 'Baritone sax', 36, 69 },
  { 'Flute', 60, 96 }, { 'Oboe', 58, 91 }, { 'Clarinet', 50, 91 }, { 'Bassoon', 34, 75 },
  { 'Violin', 55, 100 }, { 'Viola', 48, 88 }, { 'Cello', 36, 81 }, { 'Double bass', 28, 67 },
  { 'Guitar', 40, 88 }, { 'Bass guitar with 4 strings', 28, 67 }, { 'Bass guitar with 5 strings', 23, 67 },
  { 'Soprano voice', 60, 84 }, { 'Alto voice', 53, 77 }, { 'Tenor voice', 48, 72 },
  { 'Baritone voice', 43, 67 }, { 'Bass voice', 40, 64 },
}
local NAMES = { 'C', 'D flat', 'D', 'E flat', 'E', 'F', 'F sharp', 'G', 'A flat', 'A', 'B flat', 'B' }
local MOST_SPOKEN = 5

local function note_name(pitch)
  return string.format('%s %d', NAMES[pitch % 12 + 1], pitch // 12 - 1)
end

local function where(time)
  local beat, bar = reaper.TimeMap2_timeToBeats(0, time)
  return string.format('bar %d beat %d', bar + 1, math.floor(beat + 0.05) + 1)
end

local function main()
  local notes, items, skipped = {}, 0, 0
  for i = 0, reaper.CountSelectedMediaItems(0) - 1 do
    local take = reaper.GetActiveTake(reaper.GetSelectedMediaItem(0, i))
    if take and reaper.TakeIsMIDI(take) then
      items = items + 1
      local _, count = reaper.MIDI_CountEvts(take)
      for n = 0, count - 1 do
        local _, _, muted, from, _, _, pitch = reaper.MIDI_GetNote(take, n)
        if not muted then
          notes[#notes + 1] = { pitch = pitch, time = reaper.MIDI_GetProjTimeFromPPQPos(take, from) }
        end
      end
    else
      skipped = skipped + 1
    end
  end
  if items == 0 then a11y.abort('Select the MIDI items you want to check first.') end
  if #notes == 0 then a11y.abort('There are no notes in the selected MIDI.') end

  local query = a11y.prompt('Check range', 'Which instrument or voice:',
                            a11y.recall('range_instrument', ''))
  if not query then a11y.abort('Cancelled.') end
  local function label(x) return x[1] end
  local matches = query:match('%S') and a11y.filter(query, INSTRUMENTS, label) or INSTRUMENTS
  for _, x in ipairs(matches) do
    if x[1]:lower() == query:lower() then matches = { x } break end
  end
  if #matches == 0 then
    a11y.abort(string.format('I do not have a range for %s. Leave the box empty to hear ' ..
                             'the ones I know.', query))
  end
  local picked = a11y.pick('Check range', matches, label)
  if not picked then a11y.abort('Cancelled.') end
  a11y.remember('range_instrument', picked[1])

  table.sort(notes, function(a, b)
    if a.time ~= b.time then return a.time < b.time end
    return a.pitch < b.pitch
  end)
  local name, low, high = picked[1], picked[2], picked[3]
  local lowest, highest, under, over, spoken = 127, 0, 0, 0, {}
  for _, note in ipairs(notes) do
    lowest, highest = math.min(lowest, note.pitch), math.max(highest, note.pitch)
    local out = note.pitch < low or note.pitch > high
    if note.pitch < low then under = under + 1 elseif out then over = over + 1 end
    if out and #spoken < MOST_SPOKEN then
      spoken[#spoken + 1] = note_name(note.pitch) .. ' at ' .. where(note.time)
    end
  end

  local message
  if under + over == 0 then
    message = string.format('All %s can be played. The part goes from %s to %s, and %s goes ' ..
      'from %s to %s.', a11y.plural(#notes, 'note'), note_name(lowest), note_name(highest),
      name, note_name(low), note_name(high))
    if #notes == 1 then message = message:gsub('^All 1 note', 'The 1 note') end
  else
    local counts = {}
    if over > 0 then counts[#counts + 1] = over .. ' too high' end
    if under > 0 then counts[#counts + 1] = under .. ' too low' end
    message = string.format('%s out of %s: %s. %s goes from %s to %s. %s: %s.',
      under + over, a11y.plural(#notes, 'note'), a11y.list_phrase(counts), name,
      note_name(low), note_name(high),
      under + over > #spoken and string.format('The first %d', #spoken) or 'Out of range',
      table.concat(spoken, '; '))
  end
  if skipped > 0 then
    message = message .. string.format(' Skipped %s with no MIDI.', a11y.plural(skipped, 'item'))
  end
  a11y.speak(message)
end

a11y.run(main)
