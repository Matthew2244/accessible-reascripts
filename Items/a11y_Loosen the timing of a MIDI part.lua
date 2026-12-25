--[[
  @description Loosen the timing of a MIDI part (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    Takes MIDI that is locked to the grid and makes it feel played. Select
    the MIDI items, then say two things: how loose, in milliseconds, and
    how far to lean. A lean above 0 sits the part behind the beat, a lean
    below 0 pushes it ahead.

    Run it once for each player with different numbers, so the drums, bass
    and keys do not all move together. Around 4 is a tight player and
    around 10 is a relaxed one.

    Notes in a chord stay together and land a few milliseconds apart, the
    way fingers do. Where one note ran into the next it still does, so
    slides and legato in bass, horn and string plugins keep working.
    Velocities are not changed, because many plugins use them to choose a
    slide or a mute. Pedal and other controllers stay where they are, and
    nothing moves in front of the start of its item.

    One undo step for the whole edit. Undo and run it again for a different
    take on the same numbers.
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

local CHORD = 0.010    -- notes starting this close together are one chord
local TOUCH = 0.030    -- a release this close to the next note belongs to it
local MOST = 0.040     -- no note ever moves further than this from the lean

--- A random number that is usually near 0 and rarely past 2.
local function bell()
  return math.sqrt(-2 * math.log(1 - math.random())) * math.cos(2 * math.pi * math.random())
end

local function limit(x, low, high)
  return math.max(low, math.min(high, x))
end

--- Every note in the take, in seconds, in playing order.
local function read_notes(take)
  local _, count = reaper.MIDI_CountEvts(take)
  local notes = {}
  for i = 0, count - 1 do
    local _, selected, muted, from, to, chan, pitch, vel = reaper.MIDI_GetNote(take, i)
    notes[#notes + 1] = {
      index = i, selected = selected, muted = muted, chan = chan, pitch = pitch, vel = vel,
      from = reaper.MIDI_GetProjTimeFromPPQPos(take, from),
      to = reaper.MIDI_GetProjTimeFromPPQPos(take, to),
    }
  end
  table.sort(notes, function(a, b)
    if a.from ~= b.from then return a.from < b.from end
    return a.pitch < b.pitch
  end)
  return notes
end

--- Work out where each note goes. Changes the notes in place, adding
--- new_from and new_to.
local function loosen(notes, loose, lean, earliest)
  local drift, i = 0, 1
  while i <= #notes do
    local last = i
    while notes[last + 1] and notes[last + 1].from - notes[i].from < CHORD do last = last + 1 end
    -- A player wanders a little as well as missing by a little.
    drift = drift * 0.9 + bell() * loose * 0.2
    local shift = limit(bell() * loose * 0.8 + drift, -MOST, MOST) + lean
    for k = i, last do
      local finger = last > i and math.min(math.abs(bell()) * loose * 0.3, 0.008) or 0
      notes[k].shift = shift + finger
      notes[k].new_from = math.max(earliest, notes[k].from + notes[k].shift)
    end
    i = last + 1
  end

  for n, note in ipairs(notes) do
    -- A release that met another note keeps meeting it: it moves with that
    -- note. Otherwise the note simply keeps its length.
    local shift, nearest = note.new_from - note.from, TOUCH
    for k = n + 1, #notes do
      local other = notes[k]
      if other.from - note.to > TOUCH then break end
      if other.chan == note.chan and other.from - note.from >= CHORD then
        local gap = math.abs(other.from - note.to)
        if gap < nearest then nearest, shift = gap, other.new_from - other.from end
      end
    end
    note.new_to = math.max(note.new_from + 0.005, note.to + shift)
  end

  -- The same key cannot be pressed twice at once.
  local held = {}
  for _, note in ipairs(notes) do
    local key = note.chan * 128 + note.pitch
    local before = held[key]
    if before and before.new_to > note.new_from - 0.001 and before.to <= note.from + 0.001 then
      before.new_to = math.max(before.new_from + 0.002, note.new_from - 0.001)
    end
    held[key] = note
  end
end

local function main()
  local takes, skipped = {}, 0
  for i = 0, reaper.CountSelectedMediaItems(0) - 1 do
    local item = reaper.GetSelectedMediaItem(0, i)
    local take = reaper.GetActiveTake(item)
    if take and reaper.TakeIsMIDI(take) then
      takes[#takes + 1] = { take = take, item = item }
    else
      skipped = skipped + 1
    end
  end
  if #takes == 0 then
    a11y.abort('Select the MIDI items you want to loosen first.')
  end

  local answers = a11y.prompt_many('Loosen timing',
    { 'How loose in milliseconds. 4 is tight and 10 is relaxed:',
      'Lean in milliseconds. Above 0 is behind the beat and below 0 is ahead:' },
    { a11y.recall('loosen_ms', '5'), a11y.recall('loosen_lean', '0') }, 60)
  if not answers then a11y.abort('Cancelled. Nothing changed.') end
  local loose, lean = tonumber(answers[1]), tonumber(answers[2])
  if not loose or loose < 0 or loose > 30 then
    a11y.abort('The looseness has to be a number from 0 to 30. Nothing changed.')
  end
  if not lean or lean < -50 or lean > 50 then
    a11y.abort('The lean has to be a number from minus 50 to 50. Nothing changed.')
  end
  if loose == 0 and lean == 0 then
    a11y.abort('Both numbers are 0, so there was nothing to change.')
  end

  math.randomseed(math.floor(reaper.time_precise() * 1000) % 2147483647)
  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)
  local moved, total, early, late = 0, 0, 0, 0
  for _, t in ipairs(takes) do
    local notes = read_notes(t.take)
    loosen(notes, loose / 1000, lean / 1000,
           reaper.GetMediaItemInfo_Value(t.item, 'D_POSITION'))
    reaper.MIDI_DisableSort(t.take)
    for _, note in ipairs(notes) do
      reaper.MIDI_SetNote(t.take, note.index, note.selected, note.muted,
        reaper.MIDI_GetPPQPosFromProjTime(t.take, note.new_from),
        reaper.MIDI_GetPPQPosFromProjTime(t.take, note.new_to),
        note.chan, note.pitch, note.vel, true)
      local by = (note.new_from - note.from) * 1000
      moved, total = moved + 1, total + by
      early, late = math.min(early, by), math.max(late, by)
    end
    reaper.MIDI_Sort(t.take)
  end
  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('Loosen the timing of a MIDI part', -1)

  if moved == 0 then a11y.abort('There are no notes in the selected MIDI.') end
  a11y.remember('loosen_ms', answers[1])
  a11y.remember('loosen_lean', answers[2])

  local function ms(x) return string.format('%.0f', math.abs(x)) end
  local average = total / moved
  local where = math.abs(average) < 0.5 and 'On average they sit on the beat' or
    string.format('On average they sit %s milliseconds %s', ms(average),
                  average > 0 and 'behind' or 'ahead')
  local message = string.format('Loosened %s in %s. %s. The earliest moved %s ahead ' ..
    'and the latest %s behind.', a11y.plural(moved, 'note'), a11y.plural(#takes, 'item'),
    where, ms(early), ms(late))
  if skipped > 0 then
    message = message .. string.format(' Skipped %s with no MIDI.', a11y.plural(skipped, 'item'))
  end
  a11y.speak(message)
end

a11y.run(main)
