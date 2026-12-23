--[[
  @description Render a practice mix for each part (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    Rehearsal tracks for a choir or a band. Select the tracks that hold
    the parts, one track per part, and it makes a recording for each one:
    the whole song with that part up front, the other parts tucked
    behind it, and the band underneath. It finishes with one that has all
    the parts together.

    You choose how many dB the band and the other parts come down, and a
    name for the folder, which goes beside your project file. Every file
    starts at the same place and is about as loud as the next, with a
    limiter so nothing distorts. With a time selection, only that part of
    the song is rendered.

    Your levels are put back when it finishes, and it checks that every
    file was really made before it says so.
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

local FX_NAME = 'Practice mix level (temporary)'
local LOUDNESS = -16       -- LUFS, comfortable on a phone
local CEILING = -1         -- dB true peak

local NUMBERS = { 'RENDER_SETTINGS', 'RENDER_BOUNDSFLAG', 'RENDER_CHANNELS', 'RENDER_SRATE',
                  'RENDER_TAILFLAG', 'RENDER_TAILMS', 'RENDER_ADDTOPROJ', 'RENDER_DITHER',
                  'RENDER_NORMALIZE', 'RENDER_NORMALIZE_TARGET', 'RENDER_BRICKWALL' }
local STRINGS = { 'RENDER_FILE', 'RENDER_PATTERN', 'RENDER_FORMAT', 'RENDER_FORMAT2' }

local function safe_name(name)
  local out = name:gsub('[\\/:*?"<>|%$]', ' '):gsub('%s+', ' '):gsub('^%s+', ''):gsub('[%s%.]+$', '')
  return out ~= '' and out or 'Untitled'
end

local function file_size(path)
  local f = io.open(path, 'rb')
  if not f then return 0 end
  local size = f:seek('end') or 0
  f:close()
  return size
end

local function db_value(text)
  local v = tonumber((text:gsub('%s', '')))
  -- "10" and "-10" both mean "10 dB down" to someone answering this.
  return v and math.abs(v)
end

local function main()
  local parts = {}
  for i = 0, reaper.CountSelectedTracks(0) - 1 do
    local track = reaper.GetSelectedTrack(0, i)
    local _, name = reaper.GetTrackName(track)
    if reaper.GetMediaTrackInfo_Value(track, 'B_MUTE') == 1 then
      a11y.abort(name .. ' is muted, so its practice mix would be missing it. Unmute it first.')
    end
    parts[#parts + 1] = { track = track, name = name }
  end
  if #parts == 0 then
    a11y.abort('No tracks selected. Select the tracks that hold the parts, one per part.')
  end
  for i = 0, reaper.CountTracks(0) - 1 do
    if reaper.GetMediaTrackInfo_Value(reaper.GetTrack(0, i), 'I_SOLO') ~= 0 then
      a11y.abort('A track is soloed, so the mixes would be missing the rest. Unsolo everything first.')
    end
  end

  local _, project = reaper.EnumProjects(-1, '')
  local folder = project:match('^(.*)[\\/][^\\/]+$')
  if not folder then
    a11y.abort('Save the project first. The practice mixes go in a folder beside it.')
  end

  local answers = a11y.prompt_many('Practice mixes for ' .. a11y.plural(#parts, 'part'),
    { 'Folder name:', 'Bring the band down by dB:', 'Bring the other parts down by dB:' },
    { 'Practice mixes', a11y.recall('practice_band', '6'), a11y.recall('practice_others', '10') }, 60)
  if not answers then a11y.abort('Cancelled. Nothing was rendered.') end
  local band, others = db_value(answers[2]), db_value(answers[3])
  if not band or not others then
    a11y.abort('The two levels need to be numbers. Nothing was rendered.')
  end
  local out_dir = a11y.path_join(folder, safe_name(answers[1]))

  -- Work out every file name first, so nothing is half done when a name
  -- turns out to be taken.
  local jobs, used = {}, {}
  for i, part in ipairs(parts) do
    local base = safe_name(part.name) .. ' up front'
    if used[base:lower()] then base = safe_name(part.name) .. ' ' .. i .. ' up front' end
    used[base:lower()] = true
    jobs[#jobs + 1] = { name = base, lead = i }
  end
  if #parts > 1 then jobs[#jobs + 1] = { name = 'All parts' } end
  local existing = 0
  for _, job in ipairs(jobs) do
    job.path = a11y.path_join(out_dir, job.name .. '.wav')
    if file_size(job.path) > 0 then existing = existing + 1 end
  end
  if existing > 0 and not a11y.confirm('Practice mixes',
      string.format('%s already in that folder. Replace them?',
                    existing == 1 and '1 of these files is' or existing .. ' of these files are')) then
    a11y.abort('Stopped. Your files were left alone.')
  end
  reaper.RecursiveCreateDirectory(out_dir, 0)

  local old_numbers, old_strings = {}, {}
  for _, key in ipairs(NUMBERS) do old_numbers[key] = reaper.GetSetProjectInfo(0, key, 0, false) end
  for _, key in ipairs(STRINGS) do
    local _, value = reaper.GetSetProjectInfo_String(0, key, '', false)
    old_strings[key] = value
  end

  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  -- Each part gets a volume plug-in at the end of its chain. That reaches
  -- its reverb sends as well as its fader, and works whatever volume
  -- automation the track has. Moving the parts against the band, and then
  -- setting the loudness of the whole file, comes out the same as turning
  -- the band down, without having to know how the band is routed.
  local ready = true
  for _, part in ipairs(parts) do
    part.fx = reaper.TrackFX_AddByName(part.track, 'JS: utility/volume', false, -1)
    if part.fx < 0 then ready = false break end
    reaper.TrackFX_SetNamedConfigParm(part.track, part.fx, 'renamed_name', FX_NAME)
  end

  local from, to = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)
  local function set(key, value) reaper.GetSetProjectInfo(0, key, value, true) end
  local function set_text(key, value) reaper.GetSetProjectInfo_String(0, key, value, true) end
  local made, missing = 0, {}
  local ok, err = true, nil
  if ready then
    ok, err = pcall(function()
      set('RENDER_SETTINGS', 0)
      set('RENDER_BOUNDSFLAG', to > from and 2 or 1)
      set('RENDER_CHANNELS', 2)
      set('RENDER_TAILFLAG', to > from and 0 or 2)
      set('RENDER_TAILMS', 3000)
      set('RENDER_ADDTOPROJ', 0)
      set('RENDER_NORMALIZE', 1 | 64 | 128) -- to LUFS-I, with a true peak limiter
      set('RENDER_NORMALIZE_TARGET', a11y.db_to_gain(LOUDNESS))
      set('RENDER_BRICKWALL', a11y.db_to_gain(CEILING))
      set_text('RENDER_FILE', out_dir)
      set_text('RENDER_FORMAT', 'ZXZhdxgAAA==') -- 24 bit WAV
      set_text('RENDER_FORMAT2', '')
      -- In the background REAPER can take audio files offline, and offline
      -- audio renders as silence without a word of warning.
      reaper.Main_OnCommand(40101, 0)
      for _, job in ipairs(jobs) do
        for i, part in ipairs(parts) do
          local db = (not job.lead or job.lead == i) and band or band - others
          reaper.TrackFX_SetParam(part.track, part.fx, 0, db)
        end
        os.remove(job.path)
        set_text('RENDER_PATTERN', job.name)
        reaper.Main_OnCommand(42230, 0) -- render with these settings, then close the window
        if file_size(job.path) > 1000 then made = made + 1 else missing[#missing + 1] = job.name end
      end
    end)
  end

  for _, part in ipairs(parts) do
    for fx = reaper.TrackFX_GetCount(part.track) - 1, 0, -1 do
      local _, renamed = reaper.TrackFX_GetNamedConfigParm(part.track, fx, 'renamed_name')
      if renamed == FX_NAME then reaper.TrackFX_Delete(part.track, fx) end
    end
  end
  for _, key in ipairs(NUMBERS) do reaper.GetSetProjectInfo(0, key, old_numbers[key], true) end
  for _, key in ipairs(STRINGS) do reaper.GetSetProjectInfo_String(0, key, old_strings[key], true) end
  reaper.PreventUIRefresh(-1)
  reaper.Undo_EndBlock('Render practice mixes', -1)

  if not ready then a11y.abort('Reaper would not add its volume plug-in. Nothing was rendered.') end
  if not ok then error(err) end
  a11y.remember('practice_band', tostring(band))
  a11y.remember('practice_others', tostring(others))

  if made == 0 then
    a11y.abort('No files were made. Reaper may have been stopped, or the folder may be read only.')
  end
  local message = string.format('Made %s in the folder %s, beside your project. Your levels are back where they were.',
    a11y.plural(made, 'practice mix', 'practice mixes'), a11y.basename(out_dir))
  if #missing > 0 then message = message .. ' These did not get made: ' .. a11y.list_phrase(missing) .. '.' end
  a11y.speak(message)
end

a11y.run(main)
