--[[
  @description Check a finished mix (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    Checks a mix you have already bounced, before you send it to anybody.
    Bring the file into a project, select it, and run this.

    It tells you how loud it is in LUFS, the highest true peak, whether it
    clips, whether there is silence at the start or the end, and every dead
    spot in the middle with the time it happens. The full report opens in a
    box you can read at your own speed.

    You choose how quiet and how long a gap has to be before it counts as a
    dead spot. Nothing is changed.

    It reads the file itself. Track effects and faders are not included.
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

local RATE = 40

local function main()
  local item = reaper.GetSelectedMediaItem(0, 0)
  if not item then a11y.abort('No item selected. Select the mix you bounced.') end
  if reaper.CountSelectedMediaItems(0) > 1 then
    a11y.abort('More than one item is selected. Select just the mix.')
  end
  local take = reaper.GetActiveTake(item)
  if not take or reaper.TakeIsMIDI(take) then
    a11y.abort('That item has no audio in it. Select the mix you bounced.')
  end

  local answers = a11y.prompt_many('Check a finished mix',
    { 'A dead spot is quieter than (dB)', 'And longer than (seconds)' },
    { a11y.recall('mix_quiet', '-50'), a11y.recall('mix_gap', '1') }, 60)
  if not answers then a11y.abort('Cancelled.') end
  local quiet, gap = tonumber(answers[1]), tonumber(answers[2])
  if not quiet or not gap or gap <= 0 then a11y.abort('Those need to be numbers.') end
  if quiet > 0 then quiet = -quiet end

  local position = reaper.GetMediaItemInfo_Value(item, 'D_POSITION')
  local length = reaper.GetMediaItemInfo_Value(item, 'D_LENGTH')
  local source = reaper.GetMediaItemTake_Source(take)
  -- A file that was only just brought in has no peaks to read yet.
  if reaper.PCM_Source_BuildPeaks(source, 0) ~= 0 then
    while reaper.PCM_Source_BuildPeaks(source, 1) ~= 0 do end
    reaper.PCM_Source_BuildPeaks(source, 2)
  end
  local levels = a11y.read_levels(take, RATE, position, length)
  if #levels == 0 then
    a11y.abort('Reaper could not read that audio. The file may be missing or still loading.')
  end
  local spans = a11y.spans(levels, RATE, { threshold_db = quiet, min_sound = 0.05, min_gap = gap })
  if #spans == 0 then a11y.abort('That item is silent all the way through.') end

  local lines, problems = {}, 0
  local offset = reaper.GetMediaItemTakeInfo_Value(take, 'D_STARTOFFS')
  local speed = reaper.GetMediaItemTakeInfo_Value(take, 'D_PLAYRATE')
  -- The gain that would bring it to 0 tells us how far from 0 it is.
  local function measure(kind)
    local gain = reaper.CalculateNormalization(source, kind, 0, offset, offset + length * speed)
    if not gain or gain <= 0 then return nil end
    return -a11y.gain_to_db(gain)
  end
  local loudness, peak = measure(0), measure(3)
  local short = ''
  if loudness then
    short = string.format('%.1f LUFS', loudness)
    lines[#lines + 1] = 'Loudness: ' .. short .. '.'
  end
  if peak then
    lines[#lines + 1] = string.format('Highest true peak: %.1f dB.', peak)
    if peak > 0 then
      problems = problems + 1
      lines[#lines + 1] = 'It goes over 0 dB, so it can distort. Turn the mix down or limit it.'
    elseif peak > -0.95 then
      lines[#lines + 1] = 'That is close to 0 dB. Making an MP3 from it could push it over.'
    end
  end

  if spans[1].start > 0.5 then
    problems = problems + 1
    lines[#lines + 1] = 'Quiet for the first ' .. a11y.time_phrase(spans[1].start) .. '.'
  end
  local tail = #levels / RATE - spans[#spans].stop
  if tail > 3 then
    problems = problems + 1
    lines[#lines + 1] = 'Quiet for the last ' .. a11y.time_phrase(tail) .. '.'
  elseif spans[#spans].stop >= #levels / RATE - 0.05 and a11y.gain_to_db(levels[#levels]) > -45 then
    problems = problems + 1
    lines[#lines + 1] = 'It is still sounding when the file ends, so the ending may be cut off.'
  end
  for i = 2, #spans do
    problems = problems + 1
    lines[#lines + 1] = string.format('Dead spot at %s, for %s.',
      a11y.duration_phrase(spans[i - 1].stop), a11y.time_phrase(spans[i].start - spans[i - 1].stop))
  end
  if problems == 0 then
    lines[#lines + 1] = string.format('No dead spots, clipping or cut off ending found, over %s.',
      a11y.duration_phrase(length))
  end

  a11y.remember('mix_quiet', answers[1])
  a11y.remember('mix_gap', answers[2])
  local head = problems == 0 and 'No problems found.' or
    a11y.plural(problems, 'thing') .. ' to check.'
  reaper.ShowMessageBox(head .. '\n' .. table.concat(lines, '\n'), 'Check a finished mix', 0)
  a11y.speak(head .. (short ~= '' and ' ' .. short .. '.' or ''))
end

a11y.run(main)
