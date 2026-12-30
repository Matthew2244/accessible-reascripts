--[[
  @description Check if a master dips on the kick (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    A limiter can make a master louder and still hurt it: every time the kick
    hits, the voice and the keys duck for a moment. It is easy to miss on a
    busy song, and meters do not show it.

    Bring in the mix from before mastering and the master, lined up at the
    same start, and select both. This compares them at every kick and tells
    you how far the music dips, how often, and where it is worst. It also
    says how much louder the master is.

    Any strong low hit counts as a kick. Nothing is changed.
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

local PER_SECOND = 100
local BANDS = { { 40, 120 }, { 300, 6000 } }

local function main()
  if reaper.CountSelectedMediaItems(0) ~= 2 then
    a11y.abort('Select two items, the mix from before mastering and the master.')
  end
  local mixes = {}
  for i = 0, 1 do
    local item = reaper.GetSelectedMediaItem(0, i)
    local take = reaper.GetActiveTake(item)
    if not take or reaper.TakeIsMIDI(take) then a11y.abort('One of those items has no audio in it.') end
    local name = reaper.GetTakeName(take)
    if name == '' then name = a11y.basename(reaper.GetMediaSourceFileName(reaper.GetMediaItemTake_Source(take))) end
    mixes[i + 1] = { take = take, name = name, length = reaper.GetMediaItemInfo_Value(item, 'D_LENGTH') }
  end
  local length = math.min(mixes[1].length, mixes[2].length)
  if length < 5 then a11y.abort('Those are too short to compare. Use at least 5 seconds.') end
  for _, mix in ipairs(mixes) do
    local accessor = reaper.CreateTakeAudioAccessor(mix.take)
    mix.levels = a11y.listen(accessor, 0, length, BANDS, PER_SECOND)
    reaper.DestroyAudioAccessor(accessor)
    mix.loud = a11y.quantile(mix.levels[2], 0.9) or 0
    if mix.loud < 0.0003 then a11y.abort(mix.name .. ' is silent. Check that the file is there.') end
  end
  if mixes[1].loud > mixes[2].loud then mixes[1], mixes[2] = mixes[2], mixes[1] end
  local mix, master = mixes[1], mixes[2]

  -- An MP3 starts a little late, so try a few places to line them up.
  local function likeness(shift)
    local a, b = {}, {}
    for i = 40, #mix.levels[2] - 40 do
      a[#a + 1] = math.log(mix.levels[2][i] + 0.0001)
      b[#b + 1] = math.log((master.levels[2][i + shift] or 0) + 0.0001)
    end
    local ma, mb = 0, 0
    for i = 1, #a do ma, mb = ma + a[i], mb + b[i] end
    ma, mb = ma / #a, mb / #b
    local ab, aa, bb = 0, 0, 0
    for i = 1, #a do
      local x, y = a[i] - ma, b[i] - mb
      ab, aa, bb = ab + x * y, aa + x * x, bb + y * y
    end
    return aa > 0 and bb > 0 and ab / math.sqrt(aa * bb) or 0
  end
  local best, shift = -1, 0
  for s = -30, 30 do
    local score = likeness(s)
    if score > best then best, shift = score, s end
  end
  if best < 0.8 then
    a11y.abort('Those two do not sound like the same mix, or they do not start at the same place. Line them up and try again.')
  end
  local after = {}
  for i = 1, #mix.levels[2] do after[i] = master.levels[2][i + shift] or 0 end

  local dips = a11y.dips(mix.levels[2], after, a11y.low_hits(mix.levels[1], PER_SECOND), PER_SECOND)
  if #dips < 4 then a11y.abort('I could not find enough kicks to judge by. This needs a part with a steady kick and music over it.') end
  local list, deep = {}, 0
  for i, d in ipairs(dips) do
    list[i] = d.dip
    if d.dip <= -1.5 then deep = deep + 1 end
  end
  local usual = a11y.quantile(list, 0.5)
  local percent = math.floor(100 * deep / #dips + 0.5)
  local louder = 20 * math.log(master.loud / mix.loud, 10)

  local verdict
  if usual > -0.5 and percent < 10 then verdict = 'The music holds steady when the kick hits.'
  elseif usual > -1.2 then verdict = 'The music dips a little when the kick hits.'
  else verdict = 'The music ducks when the kick hits.' end
  local lines = { verdict,
    string.format('Usual change on a kick: %s.', usual > -0.05 and 'none' or string.format('%.1f dB down', -usual)),
    string.format('Kicks where it dips 1.5 dB or more: %d of %d, %d percent.', deep, #dips, percent),
    string.format('%s is %.1f dB louder than %s.', master.name, louder, mix.name) }
  if deep > 0 then
    table.sort(dips, function(x, y) return x.dip < y.dip end)
    local worst = {}
    for i = 1, math.min(3, deep) do
      worst[i] = string.format('%.1f dB at %s', -dips[i].dip, a11y.duration_phrase(dips[i].at / PER_SECOND))
    end
    lines[#lines + 1] = 'Deepest: ' .. a11y.list_phrase(worst) .. ', counted from the start of the file.'
  end
  if usual <= -0.5 or percent >= 10 then
    lines[#lines + 1] = 'To fix it, ask less of the limiter. Turn the kick down a little in the mix, or put a clipper before the limiter to catch the kick by itself.'
  end
  reaper.ShowMessageBox(table.concat(lines, '\n'), 'Check if a master dips on the kick', 0)
  a11y.speak(verdict)
end

a11y.run(main)
