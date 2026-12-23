--[[
  @description Speak how loud each track is (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    A mix check you can hear without a meter. Select tracks and it tells
    you how loud each one is, loudest first, through its effects and its
    fader. Select nothing and it measures the whole mix instead.

    Loudness is in LUFS, which is close to how loud something seems. The
    number after it is the peak. A peak above 0 dB on the whole mix means
    it will distort when you bounce it, and it says so.

    With a time selection it measures only that part, so you can compare
    a verse with a chorus. The full list opens in a box you can read at
    your own speed. REAPER has to play through the song silently to
    measure it, so a long project takes a moment. Nothing is changed.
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

-- REAPER's own dry run renders: measure without writing a file.
local ACTION = {
  tracks = { all = '42438', selection = '42439' },
  master = { all = '42440', selection = '42441' },
}

--- Turn REAPER's "KEY:value;KEY:value" report into one table per file.
local function parse(stats)
  local out, current = {}, nil
  for key, value in (stats .. ';'):gmatch('([%w_]+):(.-);') do
    if key == 'FILE' then
      current = { file = value }
      out[#out + 1] = current
    elseif current then
      current[key] = tonumber(value)
    end
  end
  return out
end

local function phrase(entry, name)
  if not entry.LUFSI or entry.LUFSI < -100 then return name .. ': silent' end
  return string.format('%s: %.1f LUFS, peak %.1f dB', name, entry.LUFSI, entry.PEAK or -150)
end

local function main()
  if reaper.CountTracks(0) == 0 then a11y.abort('There are no tracks in this project.') end

  local from, to = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)
  local scope = to > from and 'selection' or 'all'
  local where = to > from
    and string.format('from %s to %s', a11y.time_phrase(from), a11y.time_phrase(to))
    or 'for the whole project'

  local selected = {}
  for i = 0, reaper.CountSelectedTracks(0) - 1 do
    selected[#selected + 1] = reaper.GetSelectedTrack(0, i)
  end

  if #selected == 0 then
    local _, stats = reaper.GetSetProjectInfo_String(0, 'RENDER_STATS', ACTION.master[scope], false)
    local entry = parse(stats)[1]
    if not entry or not entry.LUFSI then
      a11y.abort('Reaper did not report a loudness. It may have been cancelled.')
    end
    local message = phrase(entry, 'Whole mix ' .. where)
    if (entry.PEAK or -150) > 0 then
      message = message .. '. That is over 0; so it will distort when you bounce it'
    end
    a11y.speak(message:gsub(';', ',') .. '.')
    return
  end

  -- One track at a time: a report on several at once names files, and two
  -- tracks can share a name, so there would be no telling them apart.
  reaper.PreventUIRefresh(1)
  local results, cancelled = {}, false
  for _, track in ipairs(selected) do
    reaper.SetOnlyTrackSelected(track)
    local _, stats = reaper.GetSetProjectInfo_String(0, 'RENDER_STATS', ACTION.tracks[scope], false)
    local entry = parse(stats)[1]
    if not entry then cancelled = true break end
    local _, name = reaper.GetTrackName(track)
    local number = math.floor(reaper.GetMediaTrackInfo_Value(track, 'IP_TRACKNUMBER'))
    entry.label = a11y.track_label(number, name)
    results[#results + 1] = entry
  end
  reaper.Main_OnCommand(40297, 0) -- unselect all tracks
  for _, track in ipairs(selected) do reaper.SetTrackSelected(track, true) end
  reaper.PreventUIRefresh(-1)

  if #results == 0 then a11y.abort('Reaper did not report a loudness. It may have been cancelled.') end
  table.sort(results, function(a, b) return (a.LUFSI or -999) > (b.LUFSI or -999) end)

  local lines = {}
  for _, entry in ipairs(results) do lines[#lines + 1] = phrase(entry, entry.label) end
  if cancelled then lines[#lines + 1] = 'Stopped before the rest were measured.' end
  if #lines == 1 then
    a11y.speak(lines[1] .. ', ' .. where .. '.')
  else
    reaper.ShowMessageBox('Loudest first, ' .. where .. '.\n\n' .. table.concat(lines, '\n'),
                          'How loud each track is', 0)
    a11y.speak(a11y.plural(#results, 'track') .. ' measured.')
  end
end

a11y.run(main)
