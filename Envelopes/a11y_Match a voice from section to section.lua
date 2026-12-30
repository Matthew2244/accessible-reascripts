--[[
  @description Match a voice from section to section (accessible)
  @author Accessible ReaScripts contributors
  @version 1.0.0
  @provides [main] .
  @about
    For a singer or a rapper whose verses do not sound alike, because they
    were recorded on different days or at different distances. Select the
    track and run this. It finds each section, tells you which ones are
    quieter, thicker or darker than the rest, and asks which one sounds best
    to you. Then it brings the others to it.

    Level goes on the track's Trim Volume envelope. Tone goes on one ReaEQ
    at the top of the effects chain, with one low mid band and one high
    shelf that change from section to section. One undo takes it all back.

    If the project has two or more regions with singing in them, the regions
    are the sections. If not, a new section starts after a long enough break,
    and you choose how long. With a time selection it only does that part.

    It listens to the recording itself, before effects.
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

local FX_NAME = 'Match sections (accessible)'
local PER_SECOND = 20
local BANDS = { { 80, 200 }, { 200, 600 }, { 600, 4000 }, { 4000, 10000 } }
local RANGE = 6
local REACH = 1.3 -- a band is strongest in its middle, so it takes this much to move the whole range

local function find_sections(levels, start, finish, gap)
  local _, gate = a11y.working_level(levels)
  if not gate then return {} end
  local phrases = a11y.spans(levels, PER_SECOND, { threshold_db = gate, min_sound = 0.1, min_gap = 0.5 })
  local function sung(from, to)
    local first, last, sum = nil, nil, 0
    for _, p in ipairs(phrases) do
      local a, b = math.max(from, p.start), math.min(to, p.stop)
      if b > a then first, last, sum = first or a, b, sum + b - a end
    end
    return first, last, sum
  end
  local regions = {}
  local i = 0
  while true do
    local ok, is_region, from, to, name = reaper.EnumProjectMarkers(i)
    if ok == 0 then break end
    if is_region and to > start and from < finish then
      local a, b, sum = sung(from - start, to - start)
      if sum >= 2 then regions[#regions + 1] = { start = a, stop = b, name = name } end
    end
    i = i + 1
  end
  table.sort(regions, function(x, y) return x.start < y.start end)
  local clean = #regions >= 2
  for k = 2, #regions do clean = clean and regions[k].start >= regions[k - 1].stop - 0.001 end
  if clean then return regions, true end
  local list = {}
  for _, s in ipairs(a11y.spans(levels, PER_SECOND, { threshold_db = gate, min_sound = 2, min_gap = gap })) do
    list[#list + 1] = { start = s.start, stop = s.stop }
  end
  return list, false
end

local function describe(section, middle)
  local words = {}
  local function add(db, up, down, limit)
    if db >= limit then words[#words + 1] = string.format('%.1f dB %s', db, up)
    elseif db <= -limit then words[#words + 1] = string.format('%.1f dB %s', -db, down) end
  end
  add(section.tone.level - middle.level, 'louder', 'quieter', 0.7)
  add(section.tone.thick - middle.thick, 'thicker', 'thinner', 1)
  add(section.tone.bright - middle.bright, 'brighter', 'darker', 1)
  return #words == 0 and 'like most of them' or a11y.list_phrase(words)
end

local function add_eq(track)
  local fx = reaper.TrackFX_AddByName(track, 'ReaEQ (Cockos)', false, -1000)
  if fx < 0 then return nil end
  reaper.TrackFX_SetPresetByIndex(track, fx, -2) -- the plug-in's own default
  reaper.TrackFX_SetNamedConfigParm(track, fx, 'renamed_name', FX_NAME)
  local params = {}
  for _, want in ipairs({ { kind = 2, freq = 350, wide = 2.2, key = 'thick' }, { kind = 4, freq = 3500, key = 'bright' } }) do
    reaper.TrackFX_SetEQParam(track, fx, want.kind, 0, 0, want.freq, false)
    if want.wide then reaper.TrackFX_SetEQParam(track, fx, want.kind, 0, 2, want.wide, false) end
    for p = 0, reaper.TrackFX_GetNumParams(track, fx) - 1 do
      local ok, kind, index, what = reaper.TrackFX_GetEQParam(track, fx, p)
      if ok and kind == want.kind and index == 0 and what == 1 then params[want.key] = p end
    end
  end
  return params.thick and params.bright and fx or nil, params
end

local function main()
  if reaper.CountSelectedTracks(0) ~= 1 then a11y.abort('Select one track, the voice to match.') end
  local track = reaper.GetSelectedTrack(0, 0)
  for i = 0, reaper.TrackFX_GetCount(track) - 1 do
    local _, name = reaper.TrackFX_GetNamedConfigParm(track, i, 'renamed_name')
    if name == FX_NAME then
      a11y.abort('This track has already been matched. Undo that first, or remove the effect called ' .. FX_NAME .. '.')
    end
  end
  local start, finish = a11y.span_of({ track })
  local levels, read = {}, 0
  if finish > start then levels, read = a11y.track_levels(track, PER_SECOND, start, finish) end
  if read == 0 then a11y.abort('There is no recorded sound there to match.') end

  local gap = 4
  local sections, from_regions = find_sections(levels, start, finish, gap)
  if not from_regions then
    local answer = a11y.prompt('Match a voice from section to section',
      'A new section starts after a break of how many seconds:', a11y.recall('match_gap', '4'), 60)
    if not answer then a11y.abort('Cancelled. Nothing changed.') end
    gap = tonumber(answer)
    if not gap or gap < 0.5 then a11y.abort('The break needs to be half a second or longer. Nothing changed.') end
    a11y.remember('match_gap', answer)
    sections = find_sections(levels, start, finish, gap)
  end
  if #sections < 2 then
    a11y.abort('I only hear one section there. Try a shorter break, or put a region around each section. Nothing changed.')
  end

  local accessor = reaper.CreateTrackAudioAccessor(track)
  local heard = {}
  for _, s in ipairs(sections) do
    local bands = a11y.listen(accessor, start + s.start, start + s.stop, BANDS, PER_SECOND)
    s.tone = a11y.voice_tone(bands, 1, #bands[1])
    if s.tone then heard[#heard + 1] = s end
  end
  reaper.DestroyAudioAccessor(accessor)
  sections = heard
  if #sections < 2 then a11y.abort('I only hear one section there. Nothing changed.') end

  local middle = {}
  for _, key in ipairs({ 'level', 'thick', 'bright' }) do
    local list = {}
    for i, s in ipairs(sections) do list[i] = s.tone[key] end
    middle[key] = a11y.quantile(list, 0.5)
  end
  local target, chosen = a11y.pick('Match a voice from section to section', sections, function(s)
    local where = 'at ' .. a11y.duration_phrase(start + s.start)
    if s.name and s.name ~= '' then where = s.name .. ' ' .. where end
    return where .. ' is ' .. describe(s, middle)
  end, 12, 'Which section sounds best? The others will be matched to it.')
  if not target then a11y.abort('Cancelled. Nothing changed.') end

  reaper.Undo_BeginBlock()
  local fx, params = add_eq(track)
  local trim = fx and a11y.trim_envelope(track)
  local lanes = {}
  if trim then
    lanes.thick = reaper.GetFXEnvelope(track, fx, params.thick, true)
    lanes.bright = reaper.GetFXEnvelope(track, fx, params.bright, true)
  end
  if not trim or not lanes.thick or not lanes.bright then
    if fx then reaper.TrackFX_Delete(track, fx) end
    reaper.Undo_EndBlock('Match a voice from section to section', -1)
    a11y.abort('Reaper would not add the EQ or the volume envelope. Nothing changed.')
  end

  -- Each section holds one setting. The change happens in the break before it.
  local curves = { level = {}, thick = {}, bright = {} }
  local most = { level = 0, thick = 0, bright = 0 }
  local length, short = finish - start, 0
  for i, s in ipairs(sections) do
    local move = i == chosen and { level = 0, thick = 0, bright = 0 } or a11y.tone_moves(s.tone, target.tone, 1, RANGE)
    local before = sections[i - 1]
    local room = math.min(0.25, before and math.max(0.01, (s.start - before.stop) / 2) or s.start)
    for _, key in ipairs({ 'level', 'thick', 'bright' }) do
      if math.abs(move[key]) >= RANGE - 0.001 then short = short + 1 break end
    end
    for key, curve in pairs(curves) do
      most[key] = math.max(most[key], math.abs(move[key]))
      local was = before and curve[#curve][2] or 0
      if s.start - room > 0.001 then curve[#curve + 1] = { s.start - room, was } end
      curve[#curve + 1] = { math.max(0, s.start - room * 0.2), move[key] }
      curve[#curve + 1] = { s.stop, move[key] }
    end
  end
  local stop = sections[#sections].stop
  if stop + 0.3 < length then
    for _, curve in pairs(curves) do curve[#curve + 1] = { stop + 0.3, 0 } end
  end
  a11y.add_gain(trim, start, curves.level)
  for key, env in pairs(lanes) do
    reaper.DeleteEnvelopePointRange(env, -1, math.huge)
    if start > 0.01 or curves[key][1][1] > 0.01 then
      reaper.InsertEnvelopePoint(env, 0, 0.25, 0, 0, false, true)
    end
    -- A ReaEQ gain envelope runs from 0 to 1, and 0.25 is 0 dB.
    for _, m in ipairs(curves[key]) do
      reaper.InsertEnvelopePoint(env, start + m[1], 0.25 * a11y.db_to_gain(m[2] * REACH), 0, 0, false, true)
    end
    reaper.Envelope_SortPoints(env)
  end
  reaper.TrackList_AdjustWindows(false)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('Match a voice from section to section', -1)
  local message = string.format(
    '%s matched to the one at %s. The most anything moved was %.1f dB of level, %.1f in the low mids and %.1f in the highs.',
    a11y.plural(#sections - 1, 'section'), a11y.duration_phrase(start + target.start), most.level, most.thick, most.bright)
  if short > 0 then
    message = message .. string.format(' %s needed more than %d dB, so I stopped there. Listen to %s.',
      a11y.plural(short, 'section'), RANGE, short == 1 and 'that one' or 'those')
  end
  a11y.speak(message)
end

a11y.run(main)
