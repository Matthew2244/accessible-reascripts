--[[
  @description Check if two tracks are fighting (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    Select two tracks and find out whether they are in each other's way.
    It listens to both with their effects and faders on, splits the sound
    into five parts from lows to highs, and tells you how often they are
    about equally strong in the same part at the same time, and where it is
    worst.

    For low instruments it also checks whether they cancel each other, which
    makes a kick and a bass sound weak together.

    It plays both tracks through quietly to a temporary file first, so a
    long song takes a while. Use a time selection to check one part. Effects
    on a folder or the master are not included. Nothing is changed.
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

local PER_SECOND = 20
local BANDS = { { 35, 120 }, { 120, 500 }, { 500, 2000 }, { 2000, 5000 }, { 5000, 11000 } }
local NAMES = { 'the lows, 35 to 120 hertz', 'the low mids, 120 to 500 hertz', 'the mids, 500 to 2000 hertz',
                'the upper mids, 2 to 5 kilohertz', 'the highs, over 5 kilohertz' }
local NUMBERS = { 'RENDER_SETTINGS', 'RENDER_BOUNDSFLAG', 'RENDER_CHANNELS', 'RENDER_SRATE', 'RENDER_STARTPOS',
                  'RENDER_ENDPOS', 'RENDER_TAILFLAG', 'RENDER_ADDTOPROJ', 'RENDER_DITHER', 'RENDER_NORMALIZE' }
local STRINGS = { 'RENDER_FILE', 'RENDER_PATTERN', 'RENDER_FORMAT', 'RENDER_FORMAT2' }

local function render(tracks, start, finish, folder)
  local numbers, strings = {}, {}
  for _, key in ipairs(NUMBERS) do numbers[key] = reaper.GetSetProjectInfo(0, key, 0, false) end
  for _, key in ipairs(STRINGS) do
    local _, value = reaper.GetSetProjectInfo_String(0, key, '', false)
    strings[key] = value
  end
  local ok, err = pcall(function()
    local function set(key, value) reaper.GetSetProjectInfo(0, key, value, true) end
    local function text(key, value) reaper.GetSetProjectInfo_String(0, key, value, true) end
    set('RENDER_SETTINGS', 3) -- only the selected track. 2 by itself renders the whole mix
    set('RENDER_BOUNDSFLAG', 0)
    set('RENDER_STARTPOS', start)
    set('RENDER_ENDPOS', finish)
    set('RENDER_CHANNELS', 1)
    set('RENDER_SRATE', a11y.LISTEN_RATE)
    set('RENDER_TAILFLAG', 0)
    set('RENDER_ADDTOPROJ', 0)
    set('RENDER_DITHER', 0)
    set('RENDER_NORMALIZE', 0)
    text('RENDER_FILE', folder)
    text('RENDER_FORMAT', 'ZXZhdxgAAA==') -- 24 bit WAV
    text('RENDER_FORMAT2', '')
    reaper.Main_OnCommand(40101, 0) -- all media online, or it renders as silence
    for i, t in ipairs(tracks) do
      reaper.SetOnlyTrackSelected(t.track)
      t.path = a11y.path_join(folder, 'a11y listening ' .. i .. '.wav')
      os.remove(t.path)
      text('RENDER_PATTERN', 'a11y listening ' .. i)
      reaper.Main_OnCommand(42230, 0)
    end
  end)
  for _, key in ipairs(NUMBERS) do reaper.GetSetProjectInfo(0, key, numbers[key], true) end
  for _, key in ipairs(STRINGS) do reaper.GetSetProjectInfo_String(0, key, strings[key], true) end
  reaper.Main_OnCommand(40297, 0)
  for _, t in ipairs(tracks) do reaper.SetTrackSelected(t.track, true) end
  if not ok then error(err, 0) end
end

local function main()
  if reaper.CountSelectedTracks(0) ~= 2 then a11y.abort('Select two tracks to compare.') end
  local tracks = {}
  for i = 1, 2 do
    local track = reaper.GetSelectedTrack(0, i - 1)
    local _, name = reaper.GetTrackName(track)
    if reaper.GetMediaTrackInfo_Value(track, 'B_MUTE') == 1 then a11y.abort(name .. ' is muted. Unmute it first.') end
    tracks[i] = { track = track, name = name }
  end
  local start, finish = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)
  if finish - start < 1 then start, finish = 0, reaper.GetProjectLength(0) end
  if finish - start < 1 then a11y.abort('There is nothing to listen to yet.') end

  local folder = os.getenv('TMPDIR') or os.getenv('TEMP') or '/tmp'
  folder = folder:gsub('[\\/]+$', '')
  render(tracks, start, finish, folder)

  -- The third listen is both added together in the lows, to hear canceling.
  local low, blocks = { { { 35, 160 } }, { { 35, 160 } } }, {}
  for i, t in ipairs(tracks) do
    local feed, levels = a11y.band_meter(BANDS, a11y.LISTEN_RATE, a11y.LISTEN_RATE // PER_SECOND)
    local feed_low, levels_low = a11y.band_meter(low[i], a11y.LISTEN_RATE, a11y.LISTEN_RATE // PER_SECOND)
    local kept = {}
    local count = a11y.read_wav(t.path, function(samples, n)
      feed(samples, n)
      feed_low(samples, n)
      local block = {}
      for k = 1, n do block[k] = samples[k] end
      kept[#kept + 1] = block
    end)
    os.remove(t.path)
    if not count or count == 0 then a11y.abort('Reaper did not make the file to listen to. The render may have been stopped.') end
    t.levels, t.low, blocks[i] = levels, levels_low[1], kept
    if (a11y.quantile(levels[1], 1) or 0) + (a11y.quantile(levels[2], 1) or 0) + (a11y.quantile(levels[3], 1) or 0) +
       (a11y.quantile(levels[4], 1) or 0) + (a11y.quantile(levels[5], 1) or 0) < 0.0003 then
      a11y.abort(t.name .. ' is silent there, so there is nothing to compare.')
    end
  end
  local feed_sum, sum_low = a11y.band_meter({ { 35, 160 } }, a11y.LISTEN_RATE, a11y.LISTEN_RATE // PER_SECOND)
  for k = 1, math.min(#blocks[1], #blocks[2]) do
    local a, b, both = blocks[1][k], blocks[2][k], {}
    local n = math.min(#a, #b)
    for i = 1, n do both[i] = a[i] + b[i] end
    feed_sum(both, n)
  end

  local together, _, _, bands = a11y.crowding(tracks[1].levels, tracks[2].levels, 3)
  if together < PER_SECOND then
    a11y.abort(string.format('%s and %s hardly ever play at the same time, so they are not fighting.', tracks[1].name, tracks[2].name))
  end
  local order = {}
  for k = 1, #BANDS do order[k] = { band = k, percent = 100 * bands[k].together / together } end
  table.sort(order, function(x, y) return x.percent > y.percent end)
  local worst = order[1]

  local change, loud1, loud2 = {}, a11y.quantile(tracks[1].low, 0.95), a11y.quantile(tracks[2].low, 0.95)
  for i = 1, math.min(#tracks[1].low, #tracks[2].low, #sum_low[1]) do
    local a, b = tracks[1].low[i], tracks[2].low[i]
    if a > loud1 * 0.2 and b > loud2 * 0.2 and a > 0.003 and b > 0.003 and a < b * 3 and b < a * 3 then
      change[#change + 1] = 20 * math.log(math.max(1e-6, sum_low[1][i]) / math.sqrt(a * a + b * b), 10)
    end
  end
  local cancel = #change >= PER_SECOND // 2 and a11y.quantile(change, 0.5) or 0

  local verdict
  if worst.percent >= 40 then verdict = string.format('Yes, they are fighting in %s.', NAMES[worst.band])
  elseif worst.percent >= 20 then verdict = string.format('They crowd each other a little in %s.', NAMES[worst.band])
  else verdict = 'No, they each have their own space.' end
  if cancel < -2 then verdict = verdict .. ' And they cancel each other in the lows.' end

  local lines = { tracks[1].name .. ' and ' .. tracks[2].name .. '.', verdict, '',
                  'How often they are about equally strong, while both are playing:' }
  for k = 1, #BANDS do
    lines[#lines + 1] = string.format('%s: %d percent.', NAMES[k]:gsub('^the ', ''):gsub('^%l', string.upper),
      math.floor(100 * bands[k].together / together + 0.5))
  end
  if worst.percent >= 20 then
    -- The busiest five second stretches in that band.
    local counts, size = {}, PER_SECOND * 5
    for _, i in ipairs(bands[worst.band].at) do
      local slot = (i - 1) // size
      counts[slot] = (counts[slot] or 0) + 1
    end
    local slots = {}
    for slot, n in pairs(counts) do slots[#slots + 1] = { slot = slot, n = n } end
    table.sort(slots, function(x, y) return x.n > y.n or (x.n == y.n and x.slot < y.slot) end)
    local where = {}
    for i = 1, math.min(3, #slots) do where[i] = a11y.duration_phrase(start + slots[i].slot * 5) end
    lines[#lines + 1] = 'Most crowded around ' .. a11y.list_phrase(where) .. '.'
    lines[#lines + 1] = 'Things to try: turn that part down on whichever one matters less, move one to the side, or give one of them a different octave.'
  end
  if cancel < -2 then
    lines[#lines + 1] = string.format('Together the lows are %.1f dB weaker than they should be. Try inverting the polarity of one track, or moving it a few milliseconds.', -cancel)
  end
  reaper.ShowMessageBox(table.concat(lines, '\n'), 'Check if two tracks are fighting', 0)
  a11y.speak(verdict)
end

a11y.run(main)
