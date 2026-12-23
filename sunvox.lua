--[[
sunvox.lua  -  SunVox bindings for LOVE 11.x (LuaJIT FFI), single file.
Version 1.3.0 - targets the official SunVox Library 2.1.4d (headers/sunvox.h, all 96 sv_* functions declared).
NO MIDI, NO OSC: the SunVox engine runs inside your game's process; you talk to it by function calls.
Adds a first-class graph builder (addModule/connect/buildGraph) so synth patches can live as plain Lua tables.

    local sunvox = require("sunvox")
    assert(sunvox.init())                              -- load the right DLL/.so for this OS, start the engine
    local song = assert(sunvox.load("assets/song.sunvox"))
    song:play()
    song:ctlRamp("Filter", "Freq", 4000, 1.5, "smooth")  -- swell instead of jump
    song:note("Lead", "C5", 0.8, nil, 0.3)               -- one-off note, auto track, auto note-off after 0.3 s
    function love.update(dt) sunvox.update(dt) end       -- drives ramps and timers
    function love.quit() sunvox.deinit() end

See README.md for the full API and the gotchas.

-------------------------------------------------------------------------------------------------------------
CREDITS AND LICENCES

  Powered by SunVox (modular synth & tracker)
  Copyright (c) 2008 - 2026, Alexander Zolotov <nightradio@gmail.com>, WarmPlace.ru
  The SunVox Library is free to use in your own products (even commercial ones) provided that the line
  above appears in your documentation/credits (see lib.CREDIT / lib.drawCredit()) and that the TXT files in
  licenses/ are shipped with the game, including licenses/lib_sunvox-MIT.txt (source-tree MIT),
  SunDog, libFLAC, Tremor, and the notices for region clipping, libogg, libvorbis, and dr_mp3.

  Portions of this file are derived from moonvox (https://github.com/9912/moonvox, bindings by megagrump):
  the platform/architecture library table, the "copy the DLL/.so out of the .love into the save directory
  before ffi.load" technique, and the GC-based slot cleanup. Those portions remain under the MIT licence:

      LuaJIT bindings for SunVox
      Copyright 2020 megagrump@pm.me

      Permission is hereby granted, free of charge, to any person obtaining a copy of
      this software and associated documentation files (the "Software"), to deal in
      the Software without restriction, including without limitation the rights to
      use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
      of the Software, and to permit persons to whom the Software is furnished to do
      so, subject to the following conditions:

      The above copyright notice and this permission notice shall be included in all
      copies or substantial portions of the Software.

      THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
      IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
      FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
      AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
      LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
      OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
      SOFTWARE.

  Everything else in this file: the SunVox 2.1.4d cdef, the Project object, name lookup, ramps, events,
  the graph builder, helpers is new code (MIT, same terms as above), based on the earlier love_radio/sunvox.lua binding.
  moonvox bugs deliberately NOT carried over: SV_GET_MODULE_XY / _FINETUNE helpers that returned nothing,
  leaked globals (log2, out_freq...), love.errorhandler misuse, the hard 4-slot cap, math.pow.
-------------------------------------------------------------------------------------------------------------
]]

local ffi = require("ffi")
local bit = require("bit")
local MODNAME = ...                      -- the name we were required as, e.g. "sunvox" or "lib.sunvox"
local unpack = table.unpack or unpack

local lib = {
  VERSION     = "1.3.0",
  LIB_VERSION = "2.1.4d",                -- the SunVox Library build this file and libs/ were made for
  MAX_SLOTS   = 16,                      -- the engine accepts slots 0..15
  MAX_TRACKS  = 32,                      -- sv_send_event tracks 0..31 sound; higher ones are silently dead
  AUDIO_SLICE = 16,                      -- offline render slice while a clock owns the timeline
  MAX_RENDER_FRAMES = 4194304,           -- largest single render()/audioCallback() block (2^22 frames, ~95 s at 44.1 kHz)
  CREDIT = "Powered by SunVox (modular synth & tracker)\n" ..
           "Copyright (c) 2008 - 2026, Alexander Zolotov <nightradio@gmail.com>, WarmPlace.ru",
  -- note commands (sv_send_event "note" argument)
  NOTE_OFF = 128, ALL_NOTES_OFF = 129, CLEAN_SYNTHS = 130, STOP = 131, PLAY = 132, SET_PITCH = 133, CLEAN_MODULE = 140,
  -- sv_init flags
  FLAGS = { NO_DEBUG_OUTPUT = 1, OFFLINE = 2, USER_AUDIO_CALLBACK = 2, AUDIO_INT16 = 4, AUDIO_FLOAT32 = 8, ONE_THREAD = 16 },
  -- sv_get_module_flags bits
  MODULE_FLAGS = { EXISTS = 1, GENERATOR = 2, EFFECT = 4, MUTE = 8, SOLO = 16, BYPASS = 32 },
}

-- ---------------------------------------------------------------------------------------------------------
-- 1. The C declarations: every sv_* function of the 2.1.4d header (from headers/sunvox.h, STATIC_LIB block).
--    SVCALL becomes __stdcall on 32-bit Windows (the only place the header's calling convention matters).
--    Declared one by one so a clash with another binding's cdef in the same Lua state is ignored, not fatal.
-- ---------------------------------------------------------------------------------------------------------
local CDEF_TYPES = [[
typedef struct { uint8_t note; uint8_t vel; uint16_t module; uint16_t ctl; uint16_t ctl_val; } sunvox_note;
void free(void*);
]]

local CDEF_FUNCS = [[
int SVCALL sv_init( const char* config, int freq, int channels, uint32_t flags );
int SVCALL sv_deinit( void );
int SVCALL sv_get_sample_rate( void );
int SVCALL sv_update_input( void );
int SVCALL sv_audio_callback( void* buf, int frames, int latency, uint32_t out_time );
int SVCALL sv_audio_callback2( void* buf, int frames, int latency, uint32_t out_time, int in_type, int in_channels, void* in_buf );
int SVCALL sv_open_slot( int slot );
int SVCALL sv_close_slot( int slot );
int SVCALL sv_lock_slot( int slot );
int SVCALL sv_unlock_slot( int slot );
int SVCALL sv_load( int slot, const char* name );
int SVCALL sv_load_from_memory( int slot, void* data, uint32_t data_size );
int SVCALL sv_save( int slot, const char* name );
void* SVCALL sv_save_to_memory( int slot, size_t* size );
int SVCALL sv_play( int slot );
int SVCALL sv_play_from_beginning( int slot );
int SVCALL sv_stop( int slot );
int SVCALL sv_pause( int slot );
int SVCALL sv_resume( int slot );
int SVCALL sv_sync_resume( int slot );
int SVCALL sv_set_autostop( int slot, int autostop );
int SVCALL sv_get_autostop( int slot );
int SVCALL sv_end_of_song( int slot );
int SVCALL sv_rewind( int slot, int line_num );
int SVCALL sv_volume( int slot, int vol );
int SVCALL sv_set_event_t( int slot, int set, int t );
int SVCALL sv_send_event( int slot, int track_num, int note, int vel, int module, int ctl, int ctl_val );
int SVCALL sv_get_current_line( int slot );
int SVCALL sv_get_current_line2( int slot );
int SVCALL sv_get_current_signal_level( int slot, int channel );
const char* SVCALL sv_get_song_name( int slot );
int SVCALL sv_set_song_name( int slot, const char* name );
int SVCALL sv_get_base_version( int slot );
int SVCALL sv_get_song_bpm( int slot );
int SVCALL sv_get_song_tpl( int slot );
uint32_t SVCALL sv_get_song_length_frames( int slot );
uint32_t SVCALL sv_get_song_length_lines( int slot );
int SVCALL sv_get_time_map( int slot, int start_line, int len, uint32_t* dest, int flags );
int SVCALL sv_new_module( int slot, const char* type, const char* name, int x, int y, int z );
int SVCALL sv_remove_module( int slot, int mod_num );
int SVCALL sv_connect_module( int slot, int source, int destination );
int SVCALL sv_disconnect_module( int slot, int source, int destination );
int SVCALL sv_load_module( int slot, const char* file_name, int x, int y, int z );
int SVCALL sv_load_module_from_memory( int slot, void* data, uint32_t data_size, int x, int y, int z );
int SVCALL sv_sampler_load( int slot, int mod_num, const char* file_name, int sample_slot );
int SVCALL sv_sampler_load_from_memory( int slot, int mod_num, void* data, uint32_t data_size, int sample_slot );
int SVCALL sv_sampler_par( int slot, int mod_num, int sample_slot, int par, int par_val, int set );
int SVCALL sv_metamodule_load( int slot, int mod_num, const char* file_name );
int SVCALL sv_metamodule_load_from_memory( int slot, int mod_num, void* data, uint32_t data_size );
int SVCALL sv_vplayer_load( int slot, int mod_num, const char* file_name );
int SVCALL sv_vplayer_load_from_memory( int slot, int mod_num, void* data, uint32_t data_size );
int SVCALL sv_get_number_of_modules( int slot );
int SVCALL sv_find_module( int slot, const char* name );
uint32_t SVCALL sv_get_module_flags( int slot, int mod_num );
int* SVCALL sv_get_module_inputs( int slot, int mod_num );
int* SVCALL sv_get_module_outputs( int slot, int mod_num );
const char* SVCALL sv_get_module_type( int slot, int mod_num );
const char* SVCALL sv_get_module_name( int slot, int mod_num );
int SVCALL sv_set_module_name( int slot, int mod_num, const char* name );
uint32_t SVCALL sv_get_module_xy( int slot, int mod_num );
int SVCALL sv_set_module_xy( int slot, int mod_num, int x, int y );
int SVCALL sv_get_module_color( int slot, int mod_num );
int SVCALL sv_set_module_color( int slot, int mod_num, int color );
uint32_t SVCALL sv_get_module_finetune( int slot, int mod_num );
int SVCALL sv_set_module_finetune( int slot, int mod_num, int finetune );
int SVCALL sv_set_module_relnote( int slot, int mod_num, int relative_note );
uint32_t SVCALL sv_get_module_scope2( int slot, int mod_num, int channel, int16_t* dest_buf, uint32_t samples_to_read );
int SVCALL sv_module_curve( int slot, int mod_num, int curve_num, float* data, int len, int w );
int SVCALL sv_get_number_of_module_ctls( int slot, int mod_num );
const char* SVCALL sv_get_module_ctl_name( int slot, int mod_num, int ctl_num );
int SVCALL sv_get_module_ctl_value( int slot, int mod_num, int ctl_num, int scaled );
int SVCALL sv_set_module_ctl_value( int slot, int mod_num, int ctl_num, int val, int scaled );
int SVCALL sv_get_module_ctl_min( int slot, int mod_num, int ctl_num, int scaled );
int SVCALL sv_get_module_ctl_max( int slot, int mod_num, int ctl_num, int scaled );
int SVCALL sv_get_module_ctl_offset( int slot, int mod_num, int ctl_num );
int SVCALL sv_get_module_ctl_type( int slot, int mod_num, int ctl_num );
int SVCALL sv_get_module_ctl_group( int slot, int mod_num, int ctl_num );
int SVCALL sv_new_pattern( int slot, int clone, int x, int y, int tracks, int lines, int icon_seed, const char* name );
int SVCALL sv_remove_pattern( int slot, int pat_num );
int SVCALL sv_get_number_of_patterns( int slot );
int SVCALL sv_find_pattern( int slot, const char* name );
int SVCALL sv_get_pattern_x( int slot, int pat_num );
int SVCALL sv_get_pattern_y( int slot, int pat_num );
int SVCALL sv_set_pattern_xy( int slot, int pat_num, int x, int y );
int SVCALL sv_get_pattern_tracks( int slot, int pat_num );
int SVCALL sv_get_pattern_lines( int slot, int pat_num );
int SVCALL sv_set_pattern_size( int slot, int pat_num, int tracks, int lines );
const char* SVCALL sv_get_pattern_name( int slot, int pat_num );
int SVCALL sv_set_pattern_name( int slot, int pat_num, const char* name );
sunvox_note* SVCALL sv_get_pattern_data( int slot, int pat_num );
int SVCALL sv_set_pattern_event( int slot, int pat_num, int track, int line, int nn, int vv, int mm, int ccee, int xxyy );
int SVCALL sv_get_pattern_event( int slot, int pat_num, int track, int line, int column );
int SVCALL sv_pattern_mute( int slot, int pat_num, int mute );
uint32_t SVCALL sv_get_ticks( void );
uint32_t SVCALL sv_get_ticks_per_second( void );
const char* SVCALL sv_get_log( int size );
]]

local sv                                  -- the ffi library namespace once loaded
local S = { initialized = false, generation = 0, frame = 0, tried = {}, declared = false }
local slotUsed = {}                       -- [slot] = true while the engine slot is open
local projects = setmetatable({}, { __mode = "v" })   -- [slot] = Project (weak: dropped projects get GC-closed)

local function L() return rawget(_G, "love") end      -- LOVE, if we are running under it (tests may stub it)

local function declare()
  if S.declared then return true end
  local conv = (ffi.os == "Windows" and ffi.arch == "x86") and "__stdcall" or ""
  local firstErr
  pcall(ffi.cdef, CDEF_TYPES)
  for line in CDEF_FUNCS:gmatch("[^\n]+") do
    local ok, err = pcall(ffi.cdef, (line:gsub("SVCALL", conv)))
    if not ok and not tostring(err):find("redefine", 1, true) then firstErr = firstErr or err end
  end
  if firstErr then return nil, "cdef failed: " .. tostring(firstErr) end
  S.declared = true
  return true
end

local function str(p) if p == nil then return "" end return ffi.string(p) end

-- Argument checks for numbers that reach native code. Each raises error() naming the function and argument; the
-- default level 3 blames the caller of the public function that called the check.
local HUGE = math.huge
local function isFinite(v) return type(v) == "number" and v == v and v ~= HUGE and v ~= -HUGE end
local function badArg(fn, name, want, v, level)
  error(("%s: %s must be %s, got %s"):format(fn, name, want, type(v) == "number" and tostring(v) or type(v)), (level or 3) + 1)
end
local function finiteArg(v, fn, name, level)
  if not isFinite(v) then badArg(fn, name, "a finite number", v, level) end
  return v
end
local function rangeArg(v, fn, name, lo, hi, level)              -- finite and lo <= v <= hi (either bound optional)
  if not isFinite(v) or (lo and v < lo) or (hi and v > hi) then
    local want = lo and hi and ("a number %s..%s"):format(lo, hi) or lo and ("a number >= " .. lo) or ("a number <= " .. hi)
    badArg(fn, name, want, v, level)
  end
  return v
end
local function positiveArg(v, fn, name, level)
  if not isFinite(v) or v <= 0 then badArg(fn, name, "a finite number > 0", v, level) end
  return v
end
local function intArg(v, fn, name, lo, hi, level)                -- integer within lo..hi (either bound optional)
  if not isFinite(v) or v ~= math.floor(v) or (lo and v < lo) or (hi and v > hi) then
    local want = lo and hi and ("an integer %s..%s"):format(lo, hi) or lo and ("an integer >= " .. lo) or "an integer"
    badArg(fn, name, want, v, level)
  end
  return v
end
local function trackArg(v, fn, name, level) return intArg(v, fn, name or "track", 0, lib.MAX_TRACKS - 1, (level or 3) + 1) end
-- Internal: the argument checks, shared with sunvox/music.lua. Call them directly from a public function so
-- the default level 3 blames that function's caller.
lib._args = { finiteArg = finiteArg, rangeArg = rangeArg, positiveArg = positiveArg, intArg = intArg, trackArg = trackArg }

-- ---------------------------------------------------------------------------------------------------------
-- 2. Platform table + library loading  (table and copy-to-save-dir trick: from moonvox, MIT)
--    Layout:  libs/<platform>/<arch>/<sunvox.dll | sunvox.so | sunvox.dylib | libsunvox.so>
-- ---------------------------------------------------------------------------------------------------------
local FILES = { windows = "sunvox.dll", macos = "sunvox.dylib", linux = "sunvox.so", android = "libsunvox.so" }

--- Which libs/<platform>/<arch> this machine needs. Returns { platform=, arch=, file=, rel= } or nil, err.
function lib.platform()
  local l = L()
  local los = l and l.system and l.system.getOS and l.system.getOS() or nil
  local plat
  if los == "Android" then plat = "android"
  elseif ffi.os == "Windows" then plat = "windows"
  elseif ffi.os == "OSX" then plat = "macos"
  elseif ffi.os == "Linux" then plat = "linux"
  else return nil, "unsupported system: " .. tostring(los or ffi.os) .. "/" .. ffi.arch end
  local a = ffi.arch
  if a == "arm" and ffi.abi("64bit") then a = "arm64" end        -- old LuaJIT builds report arm64 as "arm"
  local arch
  if plat == "windows" and (a == "x86" or a == "x64") then arch = a
  elseif plat == "macos" and (a == "x64" or a == "arm64") then arch = a
  elseif plat == "linux" then
    if a == "x86" or a == "x64" or a == "arm64" then arch = a
    elseif a == "arm" then arch = ffi.abi("hardfp") and "armhf" or "armel" end
  elseif plat == "android" then
    if a == "x86" or a == "x64" or a == "arm64" then arch = a elseif a == "arm" then arch = "armv7" end
  end
  if not arch then return nil, "unsupported system: " .. plat .. "/" .. a end
  return { platform = plat, arch = arch, file = FILES[plat], rel = plat .. "/" .. arch .. "/" .. FILES[plat] }
end

local function moduleDir()
  local d = type(MODNAME) == "string" and MODNAME:match("^(.*)[%./][^%./]+$")
  return d and (d:gsub("%.", "/")) or ""
end

local function osPath(p) if ffi.os == "Windows" then return (p:gsub("/", "\\")) end return p end

-- Best effort, run by init: delete saveToString temp files (sunvox_tmp/lovevox_save_*.sunvox in the LOVE save
-- directory) that a crash or a kill left behind. Only our own file names are touched; the folder goes if empty.
local function sweepSaveTemp()
  local l = L()
  local fs = l and l.filesystem
  if not (fs and fs.getDirectoryItems and fs.remove and fs.getInfo) then return 0 end
  local ok, n = pcall(function()
    if not fs.getInfo("sunvox_tmp", "directory") then return 0 end
    local removed = 0
    for _, name in ipairs(fs.getDirectoryItems("sunvox_tmp")) do
      if name:match("^lovevox_save_.*%.sunvox$") and fs.remove("sunvox_tmp/" .. name) then removed = removed + 1 end
    end
    fs.remove("sunvox_tmp")                                      -- only succeeds if the folder is now empty
    return removed
  end)
  return ok and n or 0
end

-- Copy rel (inside the game, possibly a .love) to dst in the save directory, unless dst already has the same
-- content. Stale copies are found by SHA-256 (love.data.hash; size only if that is missing), the new copy is written
-- to dst..".part" and renamed into place, and the result is verified, so a failed or partial copy is never loaded.
-- Returns true, or nil + message.
local function extractBinary(rel, dst)
  local l = L()
  local fs = l and l.filesystem
  if not fs then return nil, "love.filesystem is not available" end
  local data, rerr = fs.read("data", rel)
  if not data then return nil, "could not read " .. rel .. ": " .. tostring(rerr) end
  local hash = l.data and l.data.hash
  local function digest(d) return hash and hash("sha256", d) or tostring(d:getSize()) end
  local want = digest(data)
  local function matches()
    if not fs.getInfo(dst, "file") then return false end
    local have = fs.read("data", dst)
    return have ~= nil and digest(have) == want
  end
  if matches() then return true end
  local dir = dst:match("^(.*)/[^/]*$")
  if dir then fs.createDirectory(dir) end
  local part = dst .. ".part"
  local wok, werr = fs.write(part, data)
  if not wok then pcall(fs.remove, part); return nil, "write failed: " .. tostring(werr) end
  local base = fs.getSaveDirectory()
  local from, to = osPath(base .. "/" .. part), osPath(base .. "/" .. dst)
  local rok, rerr2 = os.rename(from, to)
  if not rok then                                   -- Windows will not rename over an existing file
    os.remove(to)
    rok, rerr2 = os.rename(from, to)
  end
  if not rok then
    -- os.rename takes ANSI paths on Windows, so a save directory with non-ASCII characters can refuse it. Fall back
    -- to writing dst directly through love.filesystem (UTF-8 safe); the hash check below still rejects a bad copy.
    pcall(fs.remove, part)
    local dok, derr = fs.write(dst, data)
    if not dok then return nil, "rename failed (" .. tostring(rerr2) .. ") and direct write failed: " .. tostring(derr) end
  end
  if not matches() then return nil, "the copy does not match " .. rel .. " after writing" end
  return true
end
lib._extractBinary = extractBinary                            -- internal: exposed for the tests

-- Candidate library paths, in order. Each is { path, how }.
local function candidates(opts, plat)
  local list = {}
  local function add(p, how) if p then list[#list + 1] = { path = p, how = how } end end
  local l = L()
  add(opts.libpath, "opts.libpath")
  local fs = l and l.filesystem
  if fs and plat then
    local dirs, seen = {}, {}
    local function d(x) if x ~= nil and not seen[x] then seen[x] = true; dirs[#dirs + 1] = x end end
    d(opts.libdir); local md = moduleDir(); d(md ~= "" and (md .. "/libs") or nil); d("libs")
    for _, dir in ipairs(dirs) do
      local rel = dir .. "/" .. plat.rel
      local info = fs.getInfo(rel, "file")
      if info then
        local okd, real = pcall(fs.getRealDirectory, rel)
        local direct = okd and real and (real .. "/" .. rel)
        local f = direct and io.open(direct, "rb")
        if f then                                   -- running from a plain folder: load it in place
          f:close(); add(direct, "game folder")
        else                                        -- inside a .love/.zip or fused exe: DLLs cannot load from there,
          local dstdir = "sunvox_lib/" .. lib.LIB_VERSION .. "-" .. plat.platform .. "-" .. plat.arch
          local dst = dstdir .. "/" .. plat.file    -- so copy it into the save directory first (moonvox's trick)
          local okc, copyErr = extractBinary(rel, dst)
          if okc then
            add(fs.getSaveDirectory() .. "/" .. dst, "copied from " .. rel .. " to the save directory")
          else
            S.tried[#S.tried + 1] = "(copy of " .. rel .. " to save directory failed: " .. tostring(copyErr) .. ")"
          end
        end
      end
    end
    local base = fs.getSourceBaseDirectory()          -- beside the fused exe / the .love file
    if plat then add(base .. "/libs/" .. plat.rel, "beside the game"); add(base .. "/" .. plat.file, "beside the game") end
  end
  if plat then add(plat.file, "system search path") end
  return list
end

-- A loaded library must export every function this file leans on, not just one: a 1.9/2.0 build or an unrelated
-- library with a clashing name fails here instead of later. With `version` (sv_init's return), also require 2.1+.
-- LV21: every sv_* function that sunvox.lua or the sunvox/ helpers call directly (a test compares this list
-- with the source). Raw-only declarations that nothing here calls are not required.
local REQUIRED_SYMBOLS = {
  "sv_init", "sv_deinit", "sv_audio_callback", "sv_open_slot", "sv_close_slot", "sv_lock_slot", "sv_unlock_slot",
  "sv_load", "sv_load_from_memory", "sv_send_event", "sv_set_event_t", "sv_set_module_ctl_value",
  "sv_get_module_ctl_value", "sv_new_module", "sv_remove_module", "sv_connect_module", "sv_get_ticks",
  "sv_get_ticks_per_second", "sv_get_sample_rate",
  "sv_disconnect_module", "sv_end_of_song", "sv_find_pattern", "sv_get_autostop", "sv_get_current_line",
  "sv_get_current_line2", "sv_get_current_signal_level", "sv_get_log", "sv_get_module_color",
  "sv_get_module_ctl_group", "sv_get_module_ctl_max", "sv_get_module_ctl_min", "sv_get_module_ctl_name",
  "sv_get_module_ctl_offset", "sv_get_module_ctl_type", "sv_get_module_finetune", "sv_get_module_flags",
  "sv_get_module_inputs", "sv_get_module_name", "sv_get_module_outputs", "sv_get_module_scope2",
  "sv_get_module_type", "sv_get_module_xy", "sv_get_number_of_module_ctls", "sv_get_number_of_modules",
  "sv_get_number_of_patterns", "sv_get_pattern_event", "sv_get_pattern_lines", "sv_get_pattern_name",
  "sv_get_pattern_tracks", "sv_get_pattern_x", "sv_get_pattern_y", "sv_get_song_bpm",
  "sv_get_song_length_frames", "sv_get_song_length_lines", "sv_get_song_name", "sv_get_song_tpl",
  "sv_load_module", "sv_load_module_from_memory", "sv_new_pattern", "sv_pattern_mute", "sv_pause", "sv_play",
  "sv_play_from_beginning", "sv_remove_pattern", "sv_resume", "sv_rewind", "sv_save", "sv_save_to_memory",
  "sv_set_autostop", "sv_set_module_name", "sv_set_pattern_event", "sv_set_pattern_name", "sv_set_pattern_size",
  "sv_set_pattern_xy", "sv_set_song_name", "sv_stop", "sv_volume",
}
local MIN_VERSION = 0x020100                                  -- 2.1.0
local function checkLibrary(ns, version)
  local missing = {}
  for _, name in ipairs(REQUIRED_SYMBOLS) do
    local okf, f = pcall(function() return ns[name] end)
    if not okf or f == nil then missing[#missing + 1] = name end
  end
  if #missing > 0 then return nil, "missing " .. table.concat(missing, ", ") end
  if version ~= nil and (type(version) ~= "number" or version < MIN_VERSION) then
    return nil, ("runtime version %s is older than 2.1.0"):format(type(version) == "number" and ("0x%06x"):format(version) or tostring(version))
  end
  return true
end
lib._checkLibrary = checkLibrary                              -- internal: exposed for the tests

local function loadLibrary(opts)
  if sv then return sv end
  local plat, perr = lib.platform()
  if not plat and not opts.libpath then return nil, perr end
  local errs = {}
  for _, c in ipairs(candidates(opts, plat)) do
    local p = osPath(c.path)
    local ok, res = pcall(ffi.load, p)
    S.tried[#S.tried + 1] = p
    if ok then
      local okf, missing = checkLibrary(res)
      if okf then sv = res; lib.libpath = p; lib.libHow = c.how; return sv end
      errs[#errs + 1] = p .. "\n    loaded, but it is not a usable SunVox Library 2.1+ (" .. missing .. ")"
    else
      errs[#errs + 1] = p .. "\n    " .. tostring(res)
    end
  end
  return nil, "Could not load the SunVox library for " .. (plat and (plat.platform .. "/" .. plat.arch) or "this system") ..
    ". Tried:\n  " .. (#errs > 0 and table.concat(errs, "\n  ") or "(nothing: libs/" .. (plat and plat.rel or "?") .. " not found)") ..
    "\nPut the official 2.1.4d binary at libs/" .. (plat and plat.rel or "<platform>/<arch>/<file>") .. " or pass opts.libpath."
end

-- ---------------------------------------------------------------------------------------------------------
-- 3. init / deinit
-- ---------------------------------------------------------------------------------------------------------
-- offline render buffer, owned by lib.render(). rfmt is the C type it was allocated as, so a session with a
-- different sample format (INT16 vs FLOAT32) gets a new buffer instead of overrunning the old one.
local rbuf, rcap, rfmt
local function resetRenderBuffer() rbuf, rcap, rfmt = nil, nil, nil end

local function parseFlags(f)
  if f == nil then return 0 end
  if type(f) == "number" then return f end
  if type(f) == "string" then f = { f } end
  local v = 0
  for _, x in ipairs(f) do
    if type(x) == "number" then v = bit.bor(v, x)
    else
      local bitv = lib.FLAGS[tostring(x):upper():gsub("^SV_INIT_FLAG_", "")]
      if not bitv then
        local names = {}
        for k in pairs(lib.FLAGS) do names[#names + 1] = k end
        table.sort(names)
        error("sunvox.init: unknown flag '" .. tostring(x) .. "'. Valid: " .. table.concat(names, ", "), 3)
      end
      v = bit.bor(v, bitv)
    end
  end
  return v
end

--- Load the library and start the engine.
--- opts: freq (44100) channels (2, the only supported value) config (sv_init config string, e.g. "buffer=1024")
---       flags ({"NO_DEBUG_OUTPUT", ...} or a number; default NO_DEBUG_OUTPUT)  debug=true (don't add NO_DEBUG_OUTPUT)
---       offline=true (no audio device: you pull audio with lib.render / lib.audioCallback; implies OFFLINE+AUDIO_FLOAT32+ONE_THREAD,
---                     except that AUDIO_INT16 in flags keeps 16-bit samples and AUDIO_FLOAT32 is then not added)
---       libpath, libdir (where to look for the binary; see README)
--- Returns true, or nil + message.
function lib.init(opts)
  opts = opts or {}
  if opts.channels ~= nil and opts.channels ~= 2 then
    error("sunvox.init: channels must be 2 (stereo is the only supported output), got " .. tostring(opts.channels), 2)
  end
  if S.initialized then return true end
  local ok, err = declare(); if not ok then return nil, err end
  local lsv, lerr = loadLibrary(opts); if not lsv then return nil, lerr end
  local flags = parseFlags(opts.flags)
  if opts.flags == nil and not opts.debug then flags = bit.bor(flags, lib.FLAGS.NO_DEBUG_OUTPUT) end
  -- LV03: the raw OFFLINE flag (also named USER_AUDIO_CALLBACK) asks for offline mode just like opts.offline.
  -- Either way the format is float unless AUDIO_INT16 was asked for, so the engine and render() agree.
  if opts.offline or bit.band(flags, lib.FLAGS.OFFLINE) ~= 0 then
    flags = bit.bor(flags, lib.FLAGS.OFFLINE, lib.FLAGS.ONE_THREAD)
    if bit.band(flags, lib.FLAGS.AUDIO_INT16) == 0 then flags = bit.bor(flags, lib.FLAGS.AUDIO_FLOAT32) end
  end
  if bit.band(flags, lib.FLAGS.AUDIO_INT16) ~= 0 and bit.band(flags, lib.FLAGS.AUDIO_FLOAT32) ~= 0 then
    error("sunvox.init: AUDIO_INT16 and AUDIO_FLOAT32 cannot be combined; pick one sample format", 2)
  end
  local ret = sv.sv_init(opts.config, opts.freq or 44100, opts.channels or 2, flags)
  if ret < 0 then return nil, "sv_init failed (code " .. ret .. "): " .. lib.getLog(512) end
  local vok, verr = checkLibrary(sv, ret)
  if not vok then sv.sv_deinit(); return nil, "sunvox.init: " .. lib.libpath .. ": " .. verr end
  S.initialized = true; S.flags = flags; S.version = ret
  S.offline = bit.band(flags, lib.FLAGS.OFFLINE) ~= 0
  S.int16 = bit.band(flags, lib.FLAGS.AUDIO_INT16) ~= 0
  S.generation = S.generation + 1
  S.sampleRate = sv.sv_get_sample_rate()
  S.frame = 0
  resetRenderBuffer()                                 -- a new session never reuses the last session's buffer
  sweepSaveTemp()                                     -- stale saveToString temp files from an earlier crash
  if not lib._sentinel then                           -- safety net: engine shut down when the Lua state closes
    lib._sentinel = ffi.gc(ffi.new("int[1]"), function() pcall(lib.deinit) end)
  end
  return true
end

function lib.isInitialized() return S.initialized end
--- "2.1.4" (the library's own version number; the trailing letter of 2.1.4d is not reported by the engine)
function lib.getVersion()
  local v = S.version or 0
  return ("%d.%d.%d"):format(bit.band(bit.rshift(v, 16), 255), bit.band(bit.rshift(v, 8), 255), bit.band(v, 255))
end
function lib.getSampleRate() return S.initialized and sv.sv_get_sample_rate() or nil end
function lib.getTicks() return sv.sv_get_ticks() end
function lib.getTicksPerSecond() return sv.sv_get_ticks_per_second() end
function lib.getLog(n) if not sv then return "" end local ok, s = pcall(function() return str(sv.sv_get_log(n or 1024)) end); return ok and s or "" end
--- The raw ffi namespace: every sv_* function (lib.sv.sv_new_module(...) etc). Slot arguments are Project.slot.
function lib.raw() return sv end
-- Internal, for the failure-injection tests only: replace the native namespace (e.g. with a proxy table whose
-- functions fail) and return the previous one. Pass the returned value back to restore it.
function lib._swapNative(ns) local old = sv; sv = ns; return old end
function lib.libraryPath() return lib.libpath, lib.libHow, S.tried end

--- Shut the engine down. Call it from love.quit(). Closes every open project. Safe to call twice.
function lib.deinit()
  if not S.initialized then return true end
  local failed = {}
  for slot = 0, lib.MAX_SLOTS - 1 do
    local p = projects[slot]
    if p and p._h then
      local ok, err = p:close()
      if not ok then failed[#failed + 1] = tostring(err) end
    end
  end
  for slot in pairs(slotUsed) do
    local rc = sv.sv_close_slot(slot)                             -- orphans whose finalizer has not run yet
    if rc ~= 0 then failed[#failed + 1] = ("sv_close_slot(%d) failed (code %s)"):format(slot, tostring(rc)) end
  end
  slotUsed = {}
  S.audioTime = nil
  lib._defer.clear()
  local r = sv.sv_deinit()
  S.initialized = false
  S.offline, S.int16, S.flags, S.sampleRate = false, false, nil, nil   -- session state ends with the session
  resetRenderBuffer()
  S.generation = S.generation + 1                                -- pending GC finalizers become no-ops
  -- every project of the ended session is dead, even one whose close failed: it must never reach a slot that a
  -- later session hands to a new project
  for slot = 0, lib.MAX_SLOTS - 1 do
    local p = projects[slot]
    if p and p._h then ffi.gc(p._h, nil); p._h = nil end
  end
  for slot in pairs(projects) do projects[slot] = nil end
  if #failed > 0 then return nil, "sunvox.deinit: " .. table.concat(failed, "; ") end
  return r == 0
end

--- Offline mode: pull the next block of audio. buf must hold frames*2 values of the sample type chosen at init
--- (float by default for offline=true). Returns true if sound was produced, false for silence.
--- Optional out-time source for offline rendering. `fn(frames) -> ticks` is the sv_audio_callback
--- out_time of the next slice (system ticks). Used by sunvox.clock so event timestamps and the
--- rendered buffer share one timeline. Pass nil to clear. Real-time playback does not call this.
--- Several offline clocks share one source (sunvox.clock keeps a shared timeline and only clears it when the
--- last running clock stops). Code that installs its own source should check getAudioTimeSource first.
function lib.setAudioTimeSource(fn)
  S.audioTime = fn
end
--- The installed audio-time source function, or nil.
function lib.getAudioTimeSource() return S.audioTime end
--- How many frames render() pulls at a time while a clock owns the timeline.
--- Smaller slices place timestamped events more tightly (the engine commits a stamp
--- at the next slice) and cost more calls. 16 is the default: about one slice of
--- lateness. 64 is cheaper and about four times as loose.
function lib.setAudioSlice(n)
  if type(n) ~= "number" or n ~= n or n == math.huge or n ~= math.floor(n) or n < 1 then
    error("sunvox.setAudioSlice: n must be a positive integer, got " .. tostring(n), 2)
  end
  lib.AUDIO_SLICE = n
  return n
end
-- Internal: the engine session counter (output uses it to detect a stale session).
function lib._generation() return S.generation end

function lib.isOffline() return (S.initialized and S.offline) and true or false end

-- Offline ordered dispatch (LV01/LV02). SunVox keeps one event queue per slot and stops at the first command
-- stamped in the future, so a command stamped earlier that is queued behind it waits for it. Offline, the clock
-- therefore does not hand stamped commands to the engine when it dispatches them (inside the lookahead window).
-- It records them here, and each render slice hands the engine only the commands due inside that slice, merged
-- across every clock on the slot and sorted by stamp. Nothing stamped in the future ever waits in the engine
-- queue, so automatic note-offs, notes inserted later and direct writes are never blocked by it.
local deferred = {}          -- [slot] = array of recorded commands not yet handed to the engine
local deferredN = 0
local capturing = nil        -- { slot = , tick = , pos = , owner = , clock = } while a clock records
local lastRecorded = false   -- true when the last sendEvent/setCtlValue call was recorded instead of sent
local deferSeq = 0
local deferHook = nil        -- clock module: function() -> render position in samples, or nil without a timeline
local deferIdle = nil        -- clock module: called when the last recorded command has been handed over

local function record(slot, kind, ...)
  local list = deferred[slot]
  if not list then list = {}; deferred[slot] = list end
  deferSeq = deferSeq + 1
  if capturing.owner then capturing.owner.recorded = true end
  if capturing.occ then capturing.occ.recorded = true end
  list[#list + 1] = { kind = kind, slot = slot, tick = capturing.tick, pos = capturing.pos, seq = deferSeq,
    owner = capturing.owner, occ = capturing.occ, clock = capturing.clock, gen = S.generation, args = { ... } }
  deferredN = deferredN + 1
end

local function sendEvent(slot, track, note, vel, module, ctl, val)
  if capturing and capturing.slot == slot then
    lastRecorded = true
    record(slot, "event", track, note, vel, module, ctl, val)
    return 0
  end
  lastRecorded = false
  return sv.sv_send_event(slot, track, note, vel, module, ctl, val)
end

local function setCtlValue(slot, m, c, v, mode)
  if capturing and capturing.slot == slot then record(slot, "ctl", m, c, v, mode); return 0 end
  return sv.sv_set_module_ctl_value(slot, m, c, v, mode)
end

local function dropDeferred(pred)
  for slot, list in pairs(deferred) do
    local keep = {}
    for i = 1, #list do
      local it = list[i]
      if pred(it) then deferredN = deferredN - 1 else keep[#keep + 1] = it end
    end
    deferred[slot] = #keep > 0 and keep or nil
  end
end

-- Internal API for sunvox.clock.
local D = {}
function D.begin(slot, tick, pos, owner, clock, occ) capturing = { slot = slot, tick = tick, pos = pos, owner = owner, clock = clock, occ = occ } end
function D.finish() capturing = nil end
function D.pending() return deferredN end
local deferSweep = nil
function D.hooks(getPos, onIdle, sweep) deferHook, deferIdle, deferSweep = getPos, onIdle, sweep end
--- Drop recorded commands of one clock (optionally only those of one owner) that match pred(owner) ~= false.
function D.drop(clock, pred)
  dropDeferred(function(it) return it.clock == clock and (pred == nil or pred(it.owner) ~= false) end)
end
function D.clear() deferred, deferredN, capturing = {}, 0, nil end
lib._defer = D

local function noteOnArgs(a)
  local n = a[2]
  return type(n) == "number" and n >= 1 and n < lib.NOTE_OFF
end

local function reportCommit(clock, msg)
  if not clock then return end
  clock._commitErrs = clock._commitErrs or {}
  clock._commitErrs[#clock._commitErrs + 1] = msg
end

local function soundingOf(proj, track)
  return proj and proj._sounding and proj._sounding[track] or nil
end

local function commitDeferred(frames)
  if deferredN == 0 then return end
  local pos = deferHook and deferHook() or nil
  local limit = pos and (pos + frames) or nil
  local due = {}
  for slot, list in pairs(deferred) do
    local keep = {}
    for i = 1, #list do
      local it = list[i]
      if it.gen ~= S.generation then
        deferredN = deferredN - 1
      elseif it.owner and it.owner.cancelled and it.owner.kind ~= "off" then
        deferredN = deferredN - 1                       -- cancelled before it reached the engine
        -- LV49: a cancelled planned attack must not leave its track reservation behind
        local rec = it.occ and it.occ.rec
        local proj = it.clock and it.clock.project
        if rec and proj and not proj:isClosed() and it.kind == "event" and noteOnArgs(it.args)
            and proj._tracks[it.args[1]] == rec and soundingOf(proj, it.args[1]) ~= rec then
          proj._tracks[it.args[1]] = nil
        end
      elseif it.owner and it.owner.cancelled and it.owner.kind == "off" then
        deferredN = deferredN - 1                       -- LV26: a cancelled attack takes its paired release with it
      elseif it.refusedAt ~= nil and it.clock and it.clock._updSeq == it.refusedAt then
        keep[#keep + 1] = it                             -- LV06: a refused note-off is retried once per later update
      elseif limit == nil or it.pos < limit then
        due[#due + 1] = it
        deferredN = deferredN - 1
      else
        keep[#keep + 1] = it
      end
    end
    deferred[slot] = #keep > 0 and keep or nil
  end
  if #due == 0 then return end
  table.sort(due, function(a, b)
    if a.pos ~= b.pos then return a.pos < b.pos end
    -- same stamp: note-offs before anything else, so an off lands before the note that reuses its track
    local ar = (a.owner and a.owner.kind == "off") and 0 or 1
    local br = (b.owner and b.owner.kind == "off") and 0 or 1
    if ar ~= br then return ar < br end
    return a.seq < b.seq
  end)
  local retry = {}
  local function queueRetry(it)
    retry[#retry + 1] = it
    deferredN = deferredN + 1
  end
  for _, it in ipairs(due) do
    local slot, a = it.slot, it.args
    local o = it.owner
    local proj = it.clock and it.clock.project
    local isAutoOff = o and o.kind == "off"
    -- LV26: an automatic release belongs to one occurrence. Send it only while that occurrence is the
    -- note the engine last started on this track. A planned replacement is not sounding yet, so a real
    -- gap before it still ends the earlier note.
    if isAutoOff and proj and not proj:isClosed() then
      local sounding = soundingOf(proj, o.track)
      if o.rec ~= nil and sounding ~= o.rec then
        local ownAttackPending = sounding == nil and o.token and o.token.recorded and not o.token.committed
        if ownAttackPending then
          -- its own attack has not reached the engine yet (for example its timestamp was refused): wait
          o.waitForAttack = true
        else
          if o.prerecorded then o.committed = true end
          o.stale = true
        end
      end
    end
    if isAutoOff and o.waitForAttack then
      o.waitForAttack = nil
      it.attackWaits = (it.attackWaits or 0) + 1
      if it.attackWaits < 64 then queueRetry(it) end
    elseif not (isAutoOff and o.stale) then
      local setrc = sv.sv_set_event_t(slot, 1, it.tick)
      local stamped = setrc == 0
      local fallback = false
      local skip = false
      if not stamped then
        -- LV53: a refused timestamp must not fall through to an unstamped send.
        if isAutoOff then
          -- A release still has to happen, or the note hangs. Send it now and say so.
          fallback = true
          reportCommit(it.clock, ("recorded note-off on slot %d could not set its timestamp (%s); sent the release immediately")
            :format(slot, tostring(setrc)))
        else
          skip = true
          it.stampTries = (it.stampTries or 0) + 1
          reportCommit(it.clock, ("recorded %s on slot %d was not sent: sv_set_event_t failed (%s)")
            :format(it.kind == "event" and "event" or "controller write", slot, tostring(setrc)))
          if it.stampTries < 8 then
            it.refusedAt = it.clock and it.clock._updSeq or nil
            queueRetry(it)
          end
        end
      end
      if not skip then
        local rc
        if it.kind == "event" then rc = sendEvent(slot, a[1], a[2], a[3], a[4], a[5], a[6])
        else rc = sv.sv_set_module_ctl_value(slot, a[1], a[2], a[3], a[4]) end
        if stamped then
          local rrc = sv.sv_set_event_t(slot, 0, 0)
          if rrc ~= 0 then
            reportCommit(it.clock, ("recorded %s on slot %d: clearing the timestamp failed (%s)")
              :format(isAutoOff and "note-off" or (it.kind == "event" and "event" or "controller write"), slot, tostring(rrc)))
          end
        end
        -- LV06: a refused recorded note-off stays owed: it is tried again once per later clock update, 8 attempts in all
        if rc ~= 0 and isAutoOff then
          it.tries = (it.tries or 0) + 1
          it.refusedAt = it.clock and it.clock._updSeq or nil
          o.commitRefused = true
          local ck = it.clock
          local p = ck and ck.project
          if p and not p:isClosed() and p._tracks[o.track] == nil and o.rec then p._tracks[o.track] = o.rec end
          if it.tries < 8 then
            queueRetry(it)
          else
            o.commitGaveUp = true
            reportCommit(it.clock, ("recorded note-off on slot %d gave up after %d refused attempts (%s); the note may still sound")
              :format(slot, it.tries, tostring(rc)))
          end
        elseif rc == 0 or not isAutoOff then
          if rc ~= 0 and it.clock then
            reportCommit(it.clock, ("recorded %s on slot %d was refused by the engine (%s)"):format(
              it.kind == "event" and "event" or "controller write", slot, tostring(rc)))
          end
          if rc ~= 0 and not isAutoOff then
            -- refused attack: leave it uncommitted so a retry can still carry its identity
          end
          if rc == 0 and it.kind == "event" and proj and not proj:isClosed() then
            local track = a[1]
            if noteOnArgs(a) then
              local rec = (it.occ and it.occ.rec) or (o and o.firedRec)
              if rec then
                rec.planned = false
                proj._sounding[track] = rec
              end
            elseif a[2] == lib.NOTE_OFF or a[2] == lib.ALL_NOTES_OFF or a[2] == lib.CLEAN_SYNTHS then
              if a[2] == lib.NOTE_OFF then proj._sounding[track] = nil
              else proj._sounding = {} end
            end
          end
          if o then
            o.committed = true
            if o.planned then o.planned, o.sent = false, true end
            if o.kind == "off" and o.prerecorded and o.commitRefused and (o.sent or o.planned) then
              local p = it.clock and it.clock.project
              if p and not p:isClosed() and p._tracks[o.track] ~= nil
                  and (o.rec == nil or p._tracks[o.track] == o.rec) then
                p._tracks[o.track] = nil
              end
            end
          end
          if it.occ then it.occ.committed = true end
        end
      end
    end
  end
  for _, it in ipairs(retry) do
    local list = deferred[it.slot]
    if not list then list = {}; deferred[it.slot] = list end
    list[#list + 1] = it
  end
  if deferredN == 0 and deferIdle then deferIdle() end
end

--- Raw sv_audio_callback. Returns true (sound) / false (silence), or nil, err if the engine is not initialised.
local function audioCallback(buf, frames, latency, ticks, internal)
  if not S.initialized then return nil, "sunvox is not initialised: call sunvox.init() first" end
  if type(buf) ~= "cdata" then badArg("sunvox.audioCallback", "buf", "an ffi buffer (cdata)", buf) end
  if not internal then
    intArg(frames, "sunvox.audioCallback", "frames", 1, lib.MAX_RENDER_FRAMES)
    -- C02: a pointer's size says nothing about the allocation behind it; require a sized array of the
    -- session's sample type that holds frames * 2 samples
    local ct = tostring(ffi.typeof(buf))
    local want = S.int16 and "short" or "float"
    if not ct:match("^ctype<" .. want .. " %[") then
      error(("sunvox.audioCallback: buf must be a sized %s array (ffi.new('%s[?]', frames * 2)) for this %s session, got %s")
        :format(S.int16 and "int16_t" or "float", S.int16 and "int16_t" or "float", S.int16 and "int16" or "float", ct), 3)
    end
    -- LV48: stereo capacity depends on the session format. Float32 stereo is 8 bytes a frame, int16 stereo 4.
    if type(frames) == "number" and frames == math.floor(frames) then
      local sampleBytes = S.int16 and 2 or 4
      local need = frames * 2 * sampleBytes
      if ffi.sizeof(buf) < need then
        error(("sunvox.audioCallback: buf holds %d bytes, less than %d frames x 2 channels x %d bytes")
          :format(ffi.sizeof(buf), frames, sampleBytes), 3)
      end
    end
  end
  if internal then intArg(frames, "sunvox.audioCallback", "frames", 1, lib.MAX_RENDER_FRAMES) end
  if latency ~= nil then intArg(latency, "sunvox.audioCallback", "latency", 0) end
  if ticks == nil and S.audioTime then ticks = S.audioTime(frames) end
  if ticks ~= nil then finiteArg(ticks, "sunvox.audioCallback", "ticks") end
  if deferSweep then deferSweep() end
  commitDeferred(frames)
  return sv.sv_audio_callback(buf, frames, latency or 0, ticks or sv.sv_get_ticks()) ~= 0
end
--- Raw sv_audio_callback. buf must be a sized array of the session's sample type holding frames * 2 samples.
function lib.audioCallback(buf, frames, latency, ticks)
  return audioCallback(buf, frames, latency, ticks, false)
end
--- Offline convenience: renders `frames` frames into a reusable buffer and returns it (interleaved stereo,
--- float[] or int16[] to match the init flags), plus the "not silent" boolean. The buffer is reused by the next call.
--- While an audio-time source is installed (a running offline clock), the block is pulled in AUDIO_SLICE
--- chunks so sv_set_event_t can land inside the buffer instead of on a coarse engine quantum.
function lib.render(frames)
  if not (S.initialized and S.offline) then error("sunvox.render needs sunvox.init{offline=true}", 2) end
  intArg(frames, "sunvox.render", "frames", 0, lib.MAX_RENDER_FRAMES)
  local fmt = S.int16 and "int16_t[?]" or "float[?]"
  if not rbuf or rfmt ~= fmt or rcap < math.max(frames, 1) then
    rcap = math.max(frames, 1); rbuf = ffi.new(fmt, rcap * 2); rfmt = fmt
  end
  if frames == 0 then return rbuf, false end
  if not S.audioTime or frames <= lib.AUDIO_SLICE then
    return rbuf, audioCallback(rbuf, frames, nil, nil, true)
  end
  local sound, off = false, 0
  while off < frames do
    local n = math.min(lib.AUDIO_SLICE, frames - off)
    if audioCallback(rbuf + off * 2, n, nil, nil, true) then sound = true end
    off = off + n
  end
  return rbuf, sound
end

--- Call once per frame from love.update(dt): advances every project's ramps, timers and auto note-offs.
--- Invalid dt (NaN or negative) is treated as 0. Positive dt is never clamped, so tests can step arbitrarily.
function lib.update(dt)
  dt = dt or 0
  if dt ~= dt or dt < 0 then dt = 0 end
  S.frame = S.frame + 1
  S.inUpdate = true
  local errs = {}
  local ok, err = pcall(function()
    for slot = 0, lib.MAX_SLOTS - 1 do
      local p = projects[slot]
      if p and p._h then
        local _, e = p:update(dt)
        if e then errs[#errs + 1] = e end
      end
    end
  end)
  S.inUpdate = false                                  -- reset even when a callback threw
  if not ok then error(err, 0) end                    -- the original error, unchanged
  if #errs > 0 then return nil, table.concat(errs, "; ") end
  return true
end

-- credit ---------------------------------------------------------------------------------------------------
function lib.credit() return lib.CREDIT end
--- Draw the required credit line with love.graphics (set your own font/colour first).
function lib.drawCredit(x, y, limit, align)
  local l = L(); if l and l.graphics then l.graphics.printf(lib.CREDIT, x or 8, y or 8, limit or 600, align or "left") end
end

-- ---------------------------------------------------------------------------------------------------------
-- 4. Pitch / frequency / note helpers.  SunVox pitch: 0 = highest, 0x7800 (30720) = note C0, 256 per semitone.
--    Note numbers: 1 = C0 ... 61 = C5 (523 Hz) ... 127.
-- ---------------------------------------------------------------------------------------------------------
local LN2 = math.log(2)
local BASEFREQ = 16.333984375                              -- from SV_PITCH_TO_FREQUENCY (pitch 30720)
function lib.pitchToFreq(pitch) finiteArg(pitch, "pitchToFreq", "pitch"); return 2 ^ ((30720 - pitch) / 3072) * BASEFREQ end
--- freq must be a finite number > 0 (Hz).
function lib.freqToPitch(freq) positiveArg(freq, "freqToPitch", "freq"); return 30720 - math.log(freq / BASEFREQ) / LN2 * 3072 end
function lib.noteToPitch(note) finiteArg(note, "noteToPitch", "note"); return 30720 - (note - 1) * 256 end
function lib.pitchToNote(pitch) finiteArg(pitch, "pitchToNote", "pitch"); return (30720 - pitch) / 256 + 1 end   -- fractional
function lib.noteToFreq(note) finiteArg(note, "noteToFreq", "note"); return lib.pitchToFreq(lib.noteToPitch(note)) end
function lib.freqToNote(freq) positiveArg(freq, "freqToNote", "freq"); return lib.pitchToNote(lib.freqToPitch(freq)) end  -- fractional

local SEMI = { C = 0, D = 2, E = 4, F = 5, G = 7, A = 9, B = 11 }
local NAMES = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" }
--- "C5", "c#4", "Db3", "A-4" (tracker style) or a number 1..127  ->  note number. Errors on nonsense.
function lib.noteNumber(note)
  local n
  if type(note) == "number" then
    if not isFinite(note) then error("bad note " .. tostring(note) .. " (use e.g. 'C5', 'F#3', 'Bb4' or a number 1..127)", 3) end
    n = math.floor(note + 0.5)
  elseif type(note) == "string" then
    local letter, acc, oct = note:match("^%s*([A-Ga-g])([#b]?)%-?(%d+)%s*$")
    if not letter then error("bad note '" .. note .. "' (use e.g. 'C5', 'F#3', 'Bb4' or a number 1..127)", 3) end
    local semi = SEMI[letter:upper()] + (acc == "#" and 1 or acc == "b" and -1 or 0)
    n = 1 + tonumber(oct) * 12 + semi
  else error("bad note: expected a name or number, got " .. type(note), 3) end
  if n < 1 or n > 127 then error("note " .. tostring(note) .. " is out of range (1..127, C0..G10)", 3) end
  return n
end
function lib.noteName(n) n = math.floor(n + 0.5); return NAMES[(n - 1) % 12 + 1] .. math.floor((n - 1) / 12) end

--- Unpack sv_get_module_xy's packed value -> x, y (signed). (moonvox's version returned nothing.)
function lib.unpackXY(v)
  local x = bit.band(v, 0xFFFF); if x >= 0x8000 then x = x - 0x10000 end
  local y = bit.band(bit.rshift(v, 16), 0xFFFF); if y >= 0x8000 then y = y - 0x10000 end
  return x, y
end
--- Unpack sv_get_module_finetune's packed value -> finetune, relative_note (signed).
function lib.unpackFinetune(v)
  local f = bit.band(v, 0xFFFF); if f >= 0x8000 then f = f - 0x10000 end
  local r = bit.band(bit.rshift(v, 16), 0xFFFF); if r >= 0x8000 then r = r - 0x10000 end
  return f, r
end

-- easing curves for ramps: name -> function(t in 0..1) -> 0..1. Add your own: sunvox.curves.wobble = function(t) ... end
lib.curves = {
  linear = function(t) return t end,
  smooth = function(t) return t * t * (3 - 2 * t) end,
  smoother = function(t) return t * t * t * (t * (t * 6 - 15) + 10) end,
  ["in"] = function(t) return t * t end,
  out = function(t) return 1 - (1 - t) * (1 - t) end,
  inout = function(t) return t < 0.5 and 2 * t * t or 1 - 2 * (1 - t) * (1 - t) end,
  sine = function(t) return 0.5 - 0.5 * math.cos(t * math.pi) end,
}
lib.curves.ease = lib.curves.smooth

-- ---------------------------------------------------------------------------------------------------------
-- 5. Project: one engine slot (GC-closed when dropped; lib.deinit() / proj:close() close it deterministically)
-- ---------------------------------------------------------------------------------------------------------
local Project = {}
Project.__index = Project
lib.Project = Project

local function slotFinalizer(h)                       -- runs when the Project (and thus its handle) is garbage collected
  if S.initialized and h[1] == S.generation then
    sv.sv_close_slot(h[0]); slotUsed[h[0]] = nil; projects[h[0]] = nil
  end
end

local function openSlot()
  for attempt = 1, 2 do
    for slot = 0, lib.MAX_SLOTS - 1 do
      if not slotUsed[slot] and sv.sv_open_slot(slot) == 0 then slotUsed[slot] = true; return slot end
    end
    if attempt == 1 then collectgarbage(); collectgarbage() end   -- give dropped projects the chance to free their slots
  end
  return nil, "all " .. lib.MAX_SLOTS .. " SunVox slots are in use; call proj:close() on projects you no longer need"
end

local function newProject()
  if not S.initialized then return nil, "sunvox is not initialised: call sunvox.init() first" end
  local slot, err = openSlot(); if not slot then return nil, err end
  local p = setmetatable({
    slot = slot, clock = 0,
    trackFirst = 8, trackLast = lib.MAX_TRACKS - 1,   -- auto-allocated note tracks (patterns normally use the low ones)
    _h = ffi.gc(ffi.new("int[2]", slot, S.generation), slotFinalizer),
    _mods = nil, _ctls = {}, _ramps = {}, _pulse = {}, _timers = {}, _tracks = {}, _sounding = {}, _nextTrack = nil,
    _handlers = {}, _defs = {}, _last = {}, _pulseId = 0, _timerId = 0, _lockDepth = 0,
  }, Project)
  slotUsed[slot] = true; projects[slot] = p
  return p
end

-- One capped retry policy for automatic work the engine refused (auto note-offs, ramp writes): it is tried again
-- on each following update, RETRY_CAP attempts in all; then it stops and the failure is reported by update().
local RETRY_CAP = 8

local function live(self)
  if not self._h then error("this SunVox project has been closed", 3) end
  if self._h[1] ~= S.generation then
    error("this SunVox project belongs to an engine session that has ended (sunvox.deinit); open a new project", 3)
  end
  return self.slot
end

--- Create an empty project (no file): useful with addModule/buildGraph or the raw sv_* API.
--- opts.trackFirst / opts.trackLast: auto-note track range (default 8..31). Patternless generative
--- projects can pass { trackFirst = 0, trackLast = 31 } to use all 32 tracks.
function lib.new(opts)
  local p, err = newProject()
  if not p then return nil, err end
  if type(opts) == "table" and (opts.trackFirst ~= nil or opts.trackLast ~= nil) then
    p:setTrackRange(opts.trackFirst or p.trackFirst, opts.trackLast or p.trackLast)
  end
  return p
end

local function getSongData(source)
  if type(source) == "string" then
    if source:sub(1, 4) == "SVOX" then return source, #source, "memory" end
    local l = L()
    if l and l.filesystem and l.filesystem.getInfo(source, "file") then
      local fd, err = l.filesystem.read("data", source)
      if not fd then return nil, err, "unreadable" end
      return fd, fd:getSize(), "file"
    end
    return nil, nil, "path"
  elseif type(source) == "userdata" and source.getPointer then return source, source:getSize(), "data"
  end
  return nil, nil, "bad"
end

--- Load a project. `source` is a path (relative to LOVE's filesystem, so it works inside a .love; or an absolute
--- OS path), the raw bytes of a .sunvox file as a string, or a LOVE Data/FileData object.
--- opts.force = true skips the check for the "SVOX" file header (the engine itself accepts any bytes silently).
--- Returns the Project, or nil + message.
function lib.load(source, opts)
  if not S.initialized then return nil, "sunvox is not initialised: call sunvox.init() first" end
  if type(opts) ~= "table" then opts = {} end
  local data, size, kind = getSongData(source)
  if kind == "bad" then return nil, "sunvox.load: expected a path, file contents or a Data object, got " .. type(source) end
  if kind == "unreadable" then return nil, "sunvox.load: could not read " .. tostring(source) .. ": " .. tostring(size) end
  local label = (type(source) == "string" and #source < 300 and source:sub(1, 4) ~= "SVOX") and source or "<data>"
  if not opts.force then                                          -- the engine returns success for any junk, so look first
    local head
    if data then
      head = type(data) == "string" and data:sub(1, 4) or ffi.string(ffi.cast("const char*", data:getPointer()), math.min(4, size))
    else
      local f = io.open(source, "rb"); if f then head = f:read(4); f:close() end
    end
    if head and head ~= "SVOX" then
      return nil, "sunvox.load: '" .. label .. "' is not a SunVox project (no 'SVOX' header); pass {force=true} to try anyway"
    end
  end
  local p, err = newProject(); if not p then return nil, err end
  local rc
  if data then
    local ptr = type(data) == "string" and ffi.cast("void*", data) or ffi.cast("void*", data:getPointer())
    rc = sv.sv_load_from_memory(p.slot, ptr, size)
  else
    rc = sv.sv_load(p.slot, source)
  end
  if rc ~= 0 then
    p:close()
    return nil, "SunVox could not load '" .. label .. "' (code " .. rc .. "). " ..
      (kind == "path" and "File not found in the LOVE filesystem or on disk? " or "") .. lib.getLog(300)
  end
  return p
end
lib.loadFile, lib.loadString = lib.load, lib.load

--- Release the slot now. (Dropping the last reference does the same at the next GC.)
--- true, or nil + message if the engine refused to close the slot (the project then stays open; try again).
function Project:close()
  if not self._h then return true end
  if self._h[1] ~= S.generation or not S.initialized then
    -- stale: its session ended. Never touch the slot, which may now belong to another project.
    ffi.gc(self._h, nil); self._h = nil
    return true
  end
  -- Closed inside withLock: release the engine lock first. Unlocking a slot after sv_close_slot is refused (-1),
  -- which leaves the lock held and stalls the real-time audio thread. If the close is refused, take it again.
  local held = (self._lockDepth or 0) > 0
  if held then sv.sv_unlock_slot(self.slot) end
  local rc = sv.sv_close_slot(self.slot)
  if rc ~= 0 then
    if held and sv.sv_lock_slot(self.slot) ~= 0 then self._lockDepth = 0 end             -- still open; locked as before
    return nil, "sv_close_slot failed (code " .. tostring(rc) .. ")"
  end
  self._lockDepth = 0
  ffi.gc(self._h, nil)
  -- drop every piece of scheduled work, so a close() from inside a callback stops the rest of this update
  self._ramps, self._pulse, self._timers, self._tracks, self._last = {}, {}, {}, {}, {}
  slotUsed[self.slot] = nil
  if projects[self.slot] == self then projects[self.slot] = nil end
  -- recorded clock commands of a closed project must never reach a later project on the same slot
  local dl = deferred[self.slot]
  if dl then
    deferredN = deferredN - #dl; deferred[self.slot] = nil
    if deferredN == 0 and deferIdle then deferIdle() end
  end
  self._h = nil
  return true
end
function Project:isClosed() return self._h == nil end
function Project:__tostring() return ("SunVox project slot %d%s"):format(self.slot, self._h and "" or " (closed)") end

-- transport ------------------------------------------------------------------------------------------------
function Project:play() return sv.sv_play(live(self)) == 0 end
function Project:playFromBeginning() return sv.sv_play_from_beginning(live(self)) == 0 end
Project.play_from_beginning = Project.playFromBeginning
--- First call stops playback; a second call resets the engine to standby (kills reverb tails etc.).
function Project:stop() return sv.sv_stop(live(self)) == 0 end
function Project:pause() return sv.sv_pause(live(self)) == 0 end
function Project:resume() return sv.sv_resume(live(self)) == 0 end
function Project:rewind(line)
  if line ~= nil then intArg(line, "rewind", "line", 0) end
  return sv.sv_rewind(live(self), line or 0) == 0
end
--- true while the song is playing (sv_end_of_song == 0)
function Project:isPlaying() return sv.sv_end_of_song(live(self)) == 0 end
function Project:endOfSong() return sv.sv_end_of_song(live(self)) ~= 0 end
function Project:setAutostop(on) return sv.sv_set_autostop(live(self), on and 1 or 0) == 0 end
function Project:getAutostop() return sv.sv_get_autostop(live(self)) ~= 0 end
--- Volume as a 0..1 fraction (1 = 100%, SunVox's 256). proj:volume() reads; proj:volume(0.5) sets and returns the old value.
function Project:volume(v)
  if v ~= nil then rangeArg(v, "volume", "v", 0) end
  local old = sv.sv_volume(live(self), v and math.max(0, math.min(256, math.floor(v * 256 + 0.5))) or -1) / 256
  return old
end
--- Current line; with fine=true a fractional line (27.5 fixed point).
function Project:currentLine(fine)
  if fine then return sv.sv_get_current_line2(live(self)) / 32 end
  return sv.sv_get_current_line(live(self))
end
function Project:signalLevel(channel)
  if channel ~= nil then intArg(channel, "signalLevel", "channel", 0, 1) end
  return sv.sv_get_current_signal_level(live(self), channel or 0) / 255 end
function Project:name() return str(sv.sv_get_song_name(live(self))) end
function Project:setName(n) return sv.sv_set_song_name(live(self), n) == 0 end
function Project:bpm() return sv.sv_get_song_bpm(live(self)) end
function Project:tpl() return sv.sv_get_song_tpl(live(self)) end
function Project:lengthLines() return sv.sv_get_song_length_lines(live(self)) end
function Project:lengthFrames() return sv.sv_get_song_length_frames(live(self)) end
function Project:lengthSeconds() return sv.sv_get_song_length_frames(live(self)) / (S.sampleRate or 44100) end
function Project:save(path) return sv.sv_save(live(self), path) == 0 end

-- Windows path for saveToString. sv_save_to_memory returns a block from the DLL's own malloc(); the DLL's CRT is
-- not necessarily the one ffi.C.free resolves to in LOVE's process, and freeing through the wrong CRT can corrupt
-- the heap. Never freeing it leaks the whole song on every call. So on Windows we let SunVox write a temporary
-- file instead (sv_save), read the bytes back and delete the file: no native block crosses the CRT boundary.
local saveSeq = 0
local function tempSavePath()
  saveSeq = saveSeq + 1
  local name = ("lovevox_save_%d_%d_%d.sunvox"):format(os.time(), math.floor(os.clock() * 1000), saveSeq)
  local l = L()
  local fs = l and l.filesystem
  if fs and fs.getSaveDirectory and fs.createDirectory and fs.createDirectory("sunvox_tmp") then
    -- the save directory is always writable; read and remove it through love.filesystem (UTF-8 safe)
    return osPath(fs.getSaveDirectory() .. "/sunvox_tmp/" .. name), "sunvox_tmp/" .. name
  end
  local dir = os.getenv("TEMP") or os.getenv("TMP") or os.getenv("TMPDIR")
  if dir then return osPath(dir .. "/" .. name) end
  return os.tmpname()
end

-- Internal: the Windows path of saveToString (also called directly by the tests). Not part of the public API.
function Project:_saveToStringFile()
  local slot = live(self)
  local path, rel = tempSavePath()
  local rc = sv.sv_save(slot, path)
  local data, err
  if rc ~= 0 then
    err = "sv_save to a temporary file failed (code " .. tostring(rc) .. "): " .. path
  elseif rel then
    data, err = L().filesystem.read(rel)
  else
    local f, ferr = io.open(path, "rb")
    if f then data = f:read("*a"); f:close() else err = ferr end
  end
  if rel then
    pcall(L().filesystem.remove, rel); pcall(L().filesystem.remove, "sunvox_tmp")   -- the folder only goes if empty
  else
    os.remove(path)
  end
  if not data then return nil, "saveToString: " .. tostring(err) end
  return data
end

--- The project as a .sunvox file in a Lua string, or nil, err.
function Project:saveToString()
  if ffi.os == "Windows" then return self:_saveToStringFile() end
  local size = ffi.new("size_t[1]")
  local p = sv.sv_save_to_memory(live(self), size)
  if p == nil then return nil, "sv_save_to_memory failed" end
  local s = ffi.string(p, size[0])
  ffi.C.free(p)                                          -- same libc as the .so/.dylib on Linux, macOS, Android
  return s
end

-- locking (only needed when you touch the slot from another thread, or use the structure-editing sv_* calls).
-- Re-entrant: addModule/connect/buildGraph can nest inside withLock without a second sv_lock_slot.
--- lock() -> true, or nil, err if sv_lock_slot failed.
function Project:lock()
  local slot = live(self)
  local d = self._lockDepth or 0
  if d == 0 then
    local rc = sv.sv_lock_slot(slot)
    if rc ~= 0 then return nil, "sv_lock_slot failed (code " .. tostring(rc) .. ")" end
  end
  self._lockDepth = d + 1
  return true
end
--- unlock() -> true; false, msg if the project is not locked (no native call); nil, err if sv_unlock_slot failed.
function Project:unlock()
  local slot = live(self)
  local d = self._lockDepth or 0
  if d <= 0 then return false, "unlock() without a matching lock()" end
  self._lockDepth = d - 1
  if d > 1 then return true end
  local rc = sv.sv_unlock_slot(slot)
  if rc ~= 0 then return nil, "sv_unlock_slot failed (code " .. tostring(rc) .. ")" end
  return true
end
local function packN(...) return { n = select("#", ...), ... } end
--- Run fn(...) between lock and unlock and return all of fn's results (nils included). Re-entrant.
--- If the lock cannot be taken, fn does not run: returns nil, err. If fn errors, it still unlocks and re-raises.
--- If the final unlock fails, returns nil, err. Closing the project inside fn is allowed (close releases the lock).
function Project:withLock(fn, ...)
  if type(fn) ~= "function" then error("withLock(fn, ...): fn must be a function", 2) end
  local ok, err = self:lock()
  if not ok then return nil, err end
  local r = packN(pcall(fn, ...))
  local uok, uerr = true, nil
  if self._h then uok, uerr = self:unlock() end
  if not r[1] then error(r[2], 0) end
  if not uok then return nil, uerr end
  return unpack(r, 2, r.n)
end
-- withLock for the graph helpers: they raise on engine failures, so a failed lock raises too.
-- fn's result rides behind a private sentinel, so a lock or unlock failure is never confused with fn
-- itself returning nil, "message".
local LOCK_OK = {}
local function locked(self, fn, level)
  local r = packN(self:withLock(function() return LOCK_OK, fn() end))
  if r[1] ~= LOCK_OK then error(tostring(r[2] or "withLock failed"), level + 1) end
  return r[2]
end

-- ---------------------------------------------------------------------------------------------------------
-- 6. Modules and controllers by name (cached; case-insensitive; helpful errors)
-- ---------------------------------------------------------------------------------------------------------
local function listNames(items, max)
  max = max or 60
  local out = {}
  for i = 1, math.min(#items, max) do out[i] = items[i] end
  if #items > max then out[#out + 1] = ("... (%d more)"):format(#items - max) end
  return table.concat(out, ", ")
end

local function modTable(self, rebuild)
  if self._mods and not rebuild then return self._mods end
  local slot = live(self)
  local t = { exact = {}, lower = {}, list = {} }
  for i = 0, sv.sv_get_number_of_modules(slot) - 1 do
    if bit.band(sv.sv_get_module_flags(slot, i), 1) ~= 0 then
      local name = str(sv.sv_get_module_name(slot, i))
      t.list[#t.list + 1] = ("'%s' (#%d %s)"):format(name, i, str(sv.sv_get_module_type(slot, i)))
      if t.exact[name] == nil then t.exact[name] = i end
      local lo = name:lower(); if t.lower[lo] == nil then t.lower[lo] = i end
    end
  end
  self._mods = t
  return t
end

--- Forget cached module/controller names (call after you add/remove/rename modules with the raw API).
function Project:refresh() self._mods = nil; self._ctls = {} end

--- Module number from a name (exact, then case-insensitive) or a number (checked). Cached.
--- "Output" (any case) always resolves to module 0, the slot's built-in output.
function Project:module(ref)
  local slot = live(self)
  if type(ref) == "number" then
    if ref >= 0 and ref == math.floor(ref) and bit.band(sv.sv_get_module_flags(slot, ref), 1) ~= 0 then return ref end
    error(("module #%s does not exist in this project; available: %s"):format(tostring(ref), listNames(modTable(self, true).list)), 2)
  elseif type(ref) ~= "string" then
    error("module must be a name or number, got " .. type(ref), 2)
  end
  if ref:lower() == "output" then
    if bit.band(sv.sv_get_module_flags(slot, 0), 1) ~= 0 then return 0 end
  end
  for pass = 1, 2 do
    local t = modTable(self, pass == 2)
    local i = t.exact[ref] or t.lower[ref:lower()]
    if i then return i end
  end
  error(("module '%s' not found; available modules: %s"):format(ref, listNames(modTable(self).list)), 2)
end

local function ctlTable(self, m, rebuild)
  if self._ctls[m] and not rebuild then return self._ctls[m] end
  local slot = live(self)
  local t = { exact = {}, lower = {}, names = {}, n = sv.sv_get_number_of_module_ctls(slot, m) }
  for c = 0, t.n - 1 do
    local name = str(sv.sv_get_module_ctl_name(slot, m, c))
    t.names[c] = name
    if t.exact[name] == nil then t.exact[name] = c end
    local lo = name:lower(); if t.lower[lo] == nil then t.lower[lo] = c end
  end
  self._ctls[m] = t
  return t
end

local function ctlList(t)
  local items = {}
  for c = 0, t.n - 1 do items[#items + 1] = ("%d '%s'"):format(c, t.names[c]) end
  return listNames(items)
end

--- Controller number on a module from a name or number. Names: exact, case-insensitive, then a unique
--- case-insensitive prefix ("cut" -> "Cutoff"). Returns ctlIndex, resolvedName.
function Project:ctlIndex(module, ctl)
  local m = self:module(module)
  local t = ctlTable(self, m)
  local mname = str(sv.sv_get_module_name(self.slot, m))
  if type(ctl) == "number" then
    if ctl >= 0 and ctl < t.n and ctl == math.floor(ctl) then return ctl, t.names[ctl], m end
    error(("controller %s is out of range on module '%s' (it has %d: %s)"):format(tostring(ctl), mname, t.n, ctlList(t)), 2)
  elseif type(ctl) ~= "string" then
    error("controller must be a name or number, got " .. type(ctl), 2)
  end
  local lo = ctl:lower()
  local c = t.exact[ctl] or t.lower[lo]
  if not c then
    local hit, many
    for i = 0, t.n - 1 do
      if t.names[i]:lower():sub(1, #lo) == lo then if hit then many = true else hit = i end end
    end
    if hit and not many then c = hit end
    if many then
      error(("controller '%s' is ambiguous on module '%s'; it prefixes several. Controllers: %s"):format(ctl, mname, ctlList(t)), 2)
    end
  end
  if not c then
    error(("controller '%s' not found on module '%s'. Controllers (index 'name'; SunVox's app shows index+1): %s"):format(ctl, mname, ctlList(t)), 2)
  end
  return c, t.names[c], m
end

-- ---------------------------------------------------------------------------------------------------------
-- 7. Controllers: set / get / ramp
--    scaled: 0 = real value, 1 = normalised 0..32768 (default; enum controllers use their real value),
--            2 = value as displayed in the SunVox app
-- ---------------------------------------------------------------------------------------------------------
local SCALED = { [0] = 0, [1] = 1, [2] = 2, real = 0, raw = 0, norm = 1, scaled = 1, normalized = 1, display = 2, shown = 2 }
local function scaledArg(s)
  if s == nil or s == true then return 1 elseif s == false then return 0 end
  local v = SCALED[s]
  if v == nil then error("scaled must be 0 (real), 1 (0..32768, default) or 2 (display); got " .. tostring(s), 3) end
  return v
end

local function ckey(m, c) return m * 65536 + c end

-- after() for internal work that belongs to module m (auto note-offs, pulse holds): removeModule drops it.
local function afterFor(self, m, seconds, fn)
  local id = self:after(seconds, fn)
  self._timers[#self._timers].module = m
  return id
end

-- SunVox stores a real (scaled 0) or display (scaled 2) write by converting it to 0..32768 and back with integer
-- truncation: landed = floor(floor((v - min) * 32768 / range) * range / 32768) + min. On every range that is not a
-- power of two most values land one step low (Amplifier "Gain" 1 lands as 0, which is silence; Filter Pro "Freq"
-- 1415 lands as 1414). realToSend returns the smallest integer that lands exactly on v (v itself when exact).
local function landsAt(lo, range, w) return math.floor(math.floor((w - lo) * 32768 / range) * range / 32768) + lo end
local function realToSend(slot, m, c, v)
  if sv.sv_get_module_ctl_type(slot, m, c) == 1 then return v end            -- enums store the value as sent
  local lo, hi = sv.sv_get_module_ctl_min(slot, m, c, 0), sv.sv_get_module_ctl_max(slot, m, c, 0)
  if hi <= lo or v <= lo or v >= hi or v ~= math.floor(v) then return v end
  for w = v, math.min(hi, v + 4) do
    if landsAt(lo, hi - lo, w) == v then return w end
  end
  return v
end

function Project:_write(m, c, v, scaled)                 -- the raw write used by ctl() and the ramp engine
  local slot = live(self)
  if not isFinite(v) then return -1 end                   -- never hand NaN/inf to the engine (it would land as garbage)
  local send, mode = v, scaled
  if scaled == 0 or scaled == 2 then
    local real = scaled == 2 and v - sv.sv_get_module_ctl_offset(slot, m, c) or v
    send, mode = realToSend(slot, m, c, real), 0
    if send == real and scaled == 2 then send, mode = v, 2 end
  end
  local rc = setCtlValue(slot, m, c, send, mode)
  if rc == 0 then self._last[ckey(m, c)] = { v = v, scaled = scaled, frame = S.frame } end   -- cache only what landed
  return rc
end

--- Set a controller now. value is in the units chosen by opts.scaled (default 1: 0..32768 across the controller's
--- whole range). Cancels any ramp running on it. Returns the integer sent.
function Project:ctl(module, ctl, value, opts)
  live(self)
  if type(opts) ~= "table" then opts = { scaled = opts } end
  if opts.base then return self:setBase(module, ctl, value, opts) end
  local c, _, m = self:ctlIndex(module, ctl)
  local scaled = scaledArg(opts.scaled)
  if type(value) ~= "number" then error("controller value must be a number, got " .. type(value), 2) end
  finiteArg(value, "ctl", "value")
  local v = math.floor(value + 0.5)
  if scaled == 1 then v = math.max(0, math.min(32768, v)) end
  local key = ckey(m, c)
  local rc = self:_write(m, c, v, scaled)
  if rc ~= 0 then return nil, "sv_set_module_ctl_value failed (" .. rc .. ")" end
  self._ramps[key] = nil; self:_cancelPulse(key)         -- LV15: a refused write leaves the running ramp/pulse
  return v
end

--- Set a controller from 0..1 of its range.
function Project:ctlNorm(module, ctl, x) return self:ctl(module, ctl, x * 32768, { scaled = 1 }) end

-- Convert a controller value between scaling modes (0 real, 1 0..32768, 2 display) with the engine's own ranges.
local function convertCtl(self, m, c, v, from, to)
  if from == to then return v end
  local s = self.slot
  local fmin, fmax = sv.sv_get_module_ctl_min(s, m, c, from), sv.sv_get_module_ctl_max(s, m, c, from)
  local tmin, tmax = sv.sv_get_module_ctl_min(s, m, c, to), sv.sv_get_module_ctl_max(s, m, c, to)
  if fmax == fmin then return tmin end
  local out = tmin + (v - fmin) * (tmax - tmin) / (fmax - fmin)
  out = math.floor(out + 0.5)
  if to == 1 then out = math.max(0, math.min(32768, out)) end
  return out
end

--- Update the return-to value of an active ctlPulse, or set the controller immediately if no pulse is running.
--- Continuous game parameters (e.g. "danger") can call this every frame without clobbering a swell in flight:
--- the pulse still finishes, then lands on the *latest* base rather than the stale pre-pulse value.
--- proj:ctl(module, ctl, value, { base = true, scaled = ... }) is an alias.
function Project:setBase(module, ctl, value, opts)
  live(self)
  if type(opts) ~= "table" then opts = { scaled = opts } end
  local c, _, m = self:ctlIndex(module, ctl)
  local scaled = scaledArg(opts.scaled)
  if type(value) ~= "number" then error("controller value must be a number, got " .. type(value), 2) end
  finiteArg(value, "setBase", "value")
  local v = math.floor(value + 0.5)
  if scaled == 1 then v = math.max(0, math.min(32768, v)) end
  local key = ckey(m, c)
  local pulse = self._pulse[key]
  if pulse then
    local pv = convertCtl(self, m, c, v, scaled, pulse.scaled)   -- the pulse keeps its own units
    pulse.base = pv
    local r = self._ramps[key]
    if r and r.pulseReturn then r.to = pv end
    return v
  end
  self._ramps[key] = nil
  local rc = self:_write(m, c, v, scaled)
  if rc ~= 0 then return nil, "sv_set_module_ctl_value failed (" .. rc .. ")" end
  return v
end

--- Read a controller. NOTE: writes are applied by the audio thread, so a value you just set can read back as
--- the old one until the next audio block has run (a few ms in real-time mode).
function Project:getCtl(module, ctl, scaled)
  live(self)
  local c, _, m = self:ctlIndex(module, ctl)
  return sv.sv_get_module_ctl_value(self.slot, m, c, scaledArg(scaled))
end

--- The last value lovevox wrote to a controller, exactly as written: v, scaled (0 real, 1 normalised, 2 display).
--- nil if lovevox never wrote it (or the module was removed). Readback is quantised; this is not.
function Project:getLastWritten(module, ctl)
  live(self)
  local c, _, m = self:ctlIndex(module, ctl)
  local l = self._last[ckey(m, c)]
  if not l then return nil end
  return l.v, l.scaled
end

--- The module's type string, e.g. "Filter Pro".
function Project:getModuleType(module)
  local slot = live(self)
  local m = self:module(module)
  return str(sv.sv_get_module_type(slot, m))
end

--- Everything about one controller: {index, name, min, max, offset, type, group, value, scaled, display, ...}
function Project:ctlInfo(module, ctl)
  local c, name, m = self:ctlIndex(module, ctl)
  local s = live(self)
  return {
    module = m, index = c, appNumber = c + 1, name = name,
    type = sv.sv_get_module_ctl_type(s, m, c) == 1 and "enum" or "normal",
    min = sv.sv_get_module_ctl_min(s, m, c, 0), max = sv.sv_get_module_ctl_max(s, m, c, 0),
    displayMin = sv.sv_get_module_ctl_min(s, m, c, 2), displayMax = sv.sv_get_module_ctl_max(s, m, c, 2),
    offset = sv.sv_get_module_ctl_offset(s, m, c), group = sv.sv_get_module_ctl_group(s, m, c),
    value = sv.sv_get_module_ctl_value(s, m, c, 0), scaled = sv.sv_get_module_ctl_value(s, m, c, 1),
    display = sv.sv_get_module_ctl_value(s, m, c, 2),
  }
end

function Project:_current(m, c, scaled)
  local key = ckey(m, c)
  local r = self._ramps[key]
  if r and r.scaled == scaled then return r.cur end
  local l = self._last[key]
  if l and l.scaled == scaled and l.frame == S.frame then return l.v end   -- written this frame, not applied yet
  return sv.sv_get_module_ctl_value(self.slot, m, c, scaled)
end

local function curveFn(curve)
  if curve == nil then return lib.curves.linear end
  if type(curve) == "function" then return curve end
  local f = lib.curves[curve]
  if not f then
    local names = {}; for k in pairs(lib.curves) do names[#names + 1] = k end; table.sort(names)
    error("unknown curve '" .. tostring(curve) .. "'. Available: " .. table.concat(names, ", ") .. " (or pass a function)", 3)
  end
  return f
end

-- The ramp engine without the pulse bookkeeping: ctlRamp and ctlPulse both start ramps through it.
-- A zero or missing duration writes the target and runs onDone before it returns.
local function startRamp(self, m, c, scaled, from, target, seconds, fn, onDone)
  local key = ckey(m, c)
  from = from or self:_current(m, c, scaled)
  if scaled == 1 then target = math.max(0, math.min(32768, target)) end
  if not seconds or seconds <= 0 then
    -- LV15: a refused instant write is an error, and onDone only runs once the target landed
    local rc = self:_write(m, c, math.floor(target + 0.5), scaled)
    if rc ~= 0 then return nil, "sv_set_module_ctl_value failed (" .. rc .. ")" end
    self._ramps[key] = nil
    if onDone then onDone(self) end
    return true
  end
  self._ramps[key] = { m = m, c = c, scaled = scaled, from = from, to = target, dur = seconds, t = 0, fn = fn,
    cur = from, sent = nil, onDone = onDone }
end

--- Glide a controller to `target` over `seconds` (driven by sunvox.update(dt) / proj:update(dt)).
--- curve: nil/"linear", "smooth", "in", "out", "inout", "sine", ... or a function(t)->0..1.
--- opts: scaled (as in ctl), from (start value; default the current one), onDone(proj).
--- A new ramp on the same controller replaces the old one, starting from where it had got to. It also cancels a
--- ctlPulse running on that controller (hold included): one controller has one automation owner at a time.
function Project:ctlRamp(module, ctl, target, seconds, curve, opts)
  live(self)
  opts = opts or {}
  local c, _, m = self:ctlIndex(module, ctl)
  local scaled = scaledArg(opts.scaled)
  if type(target) ~= "number" then error("ramp target must be a number", 2) end
  finiteArg(target, "ctlRamp", "target")
  if seconds ~= nil then rangeArg(seconds, "ctlRamp", "seconds", 0) end
  if opts.from ~= nil then finiteArg(opts.from, "ctlRamp", "opts.from") end
  local fn = curveFn(curve)
  local key = ckey(m, c)
  if not seconds or seconds <= 0 then
    local ok, err = startRamp(self, m, c, scaled, opts.from, target, seconds, fn, opts.onDone)
    if not ok then return nil, err end
    self:_cancelPulse(key)
    return ok
  end
  self:_cancelPulse(key)                                -- an old pulse (or its hold timer) can never come back over this ramp
  return startRamp(self, m, c, scaled, opts.from, target, seconds, fn, opts.onDone)
end

--- Swell and return: ramp up to `peak` in `rise` s, optionally hold, then ramp back to where it started in `fall` s.
--- opts: scaled, hold (seconds at the top), base (value to return to; default the value before the first click),
---       fallCurve, onDone. Re-triggering mid-pulse restarts the swell and still returns to the original base.
function Project:ctlPulse(module, ctl, peak, rise, fall, curve, opts)
  live(self)
  opts = opts or {}
  local c, _, m = self:ctlIndex(module, ctl)
  local scaled = scaledArg(opts.scaled)
  if type(peak) ~= "number" then error("pulse peak must be a number", 2) end
  finiteArg(peak, "ctlPulse", "peak")
  if rise ~= nil then rangeArg(rise, "ctlPulse", "rise", 0) end
  if fall ~= nil then rangeArg(fall, "ctlPulse", "fall", 0) end
  if opts.hold ~= nil then rangeArg(opts.hold, "ctlPulse", "opts.hold", 0) end
  if opts.base ~= nil then finiteArg(opts.base, "ctlPulse", "opts.base") end
  if opts.from ~= nil then finiteArg(opts.from, "ctlPulse", "opts.from") end
  local riseFn, fallFn = curveFn(curve), curveFn(opts.fallCurve or curve)
  local key = ckey(m, c)
  local st = self._pulse[key]
  local base = opts.base
  if base == nil and st then base = convertCtl(self, m, c, st.base, st.scaled, scaled) end
  if base == nil then base = self:_current(m, c, scaled) end
  self._pulseId = self._pulseId + 1
  local cur = { base = base, scaled = scaled, id = self._pulseId }
  -- Install the pulse before any ramp starts: a zero-length ramp runs its onDone synchronously, and that
  -- callback must already find this pulse as the owner (M1).
  self._pulse[key] = cur
  local function mine() return self._pulse[key] == cur end
  local function back()
    cur.hold = nil
    if not mine() then return end
    local started, serr = startRamp(self, m, c, scaled, nil, cur.base, fall or rise, fallFn, function()
      if mine() then self._pulse[key] = nil end
      if opts.onDone then opts.onDone(self) end
    end)
    if started == nil and serr then
      -- LV15: the instant return was refused; the pulse no longer owns the controller, and the error is reported
      if mine() then self._pulse[key] = nil end
      self:_retryReport(serr)
      return
    end
    local r = self._ramps[key]
    if r and mine() then r.pulseReturn = true; r.pulse = cur end   -- setBase can retarget the fall while it is in flight
  end
  local started, serr = startRamp(self, m, c, scaled, opts.from, peak, rise, riseFn, function()
    if not mine() then return end
    if opts.hold and opts.hold > 0 then cur.hold = afterFor(self, m, opts.hold, back) else back() end
  end)
  if started == nil and serr then
    -- LV15: a refused instant rise did not start; give the controller back to the pulse it replaced
    if mine() then self._pulse[key] = st end
    return nil, serr
  end
  if st and st.hold then self:cancelTimer(st.hold) end
  local r = self._ramps[key]
  if r and mine() then r.pulse = cur end
  return started
end

function Project:_cancelPulse(key)
  local st = self._pulse[key]
  if st and st.hold then self:cancelTimer(st.hold) end
  self._pulse[key] = nil
end

function Project:ctlCancel(module, ctl)
  local c, _, m = self:ctlIndex(module, ctl)
  self._ramps[ckey(m, c)] = nil; self:_cancelPulse(ckey(m, c))
end
function Project:ctlCancelAll()
  for key in pairs(self._pulse) do self:_cancelPulse(key) end
  self._ramps = {}; self._pulse = {}
end
function Project:isRamping(module, ctl)
  if module == nil then return next(self._ramps) ~= nil end
  local c, _, m = self:ctlIndex(module, ctl)
  return self._ramps[ckey(m, c)] ~= nil
end

-- timers ---------------------------------------------------------------------------------------------------
--- Run fn(proj) after `seconds` of update time. Returns an id for cancelTimer.
function Project:after(seconds, fn)
  if seconds ~= nil then rangeArg(seconds, "after", "seconds", 0) end
  if type(fn) ~= "function" then badArg("after", "fn", "a function", fn) end
  self._timerId = self._timerId + 1
  self._timers[#self._timers + 1] = { id = self._timerId, due = self.clock + (seconds or 0), fn = fn }
  return self._timerId
end
function Project:cancelTimer(id)
  for i, t in ipairs(self._timers) do if t.id == id then table.remove(self._timers, i); return true end end
  return false
end

--- Advance ramps and timers by dt seconds. sunvox.update(dt) calls this for every open project;
--- call it yourself only if you do NOT call sunvox.update (calling both would run time twice).
function Project:update(dt)
  if not self._h then return end
  dt = dt or 0
  if dt ~= dt or dt < 0 then dt = 0 end
  if not S.inUpdate then S.frame = S.frame + 1 end                -- (lib.update already counted this frame)
  self.clock = self.clock + dt
  if self._retryOffs and #self._retryOffs > 0 then
    local keep = {}
    for _, r in ipairs(self._retryOffs) do
      if self._tracks[r.track] == r.rec then                       -- still the same note instance
        if not self:_off(r.track) then
          r.tries = r.tries + 1
          if r.tries >= RETRY_CAP then
            self:_retryReport(("automatic note-off on track %d gave up after %d refused attempts; the note may still sound"):format(r.track, r.tries))
          else
            keep[#keep + 1] = r
          end
        end
      end
    end
    self._retryOffs = keep
  end
  if next(self._ramps) then
    local keys = {}
    for k in pairs(self._ramps) do keys[#keys + 1] = k end
    for _, k in ipairs(keys) do
      local r = self._ramps[k]
      if r then
        r.t = r.t + dt
        local f = r.t >= r.dur and 1 or r.t / r.dur
        local x = f >= 1 and 1 or r.fn(f)
        r.cur = r.from + (r.to - r.from) * x
        local v = math.floor(r.cur + 0.5)
        if f >= 1 then v = math.floor(r.to + 0.5) end
        local wrote = true
        if v ~= r.sent then
          wrote = self:_write(r.m, r.c, v, r.scaled) == 0
          if wrote then r.sent = v; r.fails = nil                 -- a failed write is retried next frame
          else
            r.fails = (r.fails or 0) + 1
            if r.fails >= RETRY_CAP then
              if self._ramps[k] == r then self._ramps[k] = nil end
              -- LV15: a pulse whose ramp gave up releases the controller, so setBase writes again
              if r.pulse and self._pulse[k] == r.pulse then self:_cancelPulse(k) end
              self:_retryReport(("ramp on module %d controller %d gave up after %d refused writes"):format(r.m, r.c, r.fails))
            end
          end
        end
        if f >= 1 and wrote and self._ramps[k] == r then          -- a ramp only completes once its target landed
          self._ramps[k] = nil
          if r.onDone then
            r.onDone(self)
            if not self._h then return end                        -- the callback closed the project
          end
        end
      end
    end
  end
  if #self._timers > 0 then
    -- Due timers run one at a time and each is removed only as it runs, so an error in one leaves the others
    -- queued for the next update instead of dropping them.
    local done = {}
    while self._h do
      local best
      for _, t in ipairs(self._timers) do
        if t.due <= self.clock and not done[t] then
          if not best or t.due < best.due or (t.due == best.due and t.id < best.id) then best = t end
        end
      end
      if not best then break end
      for i, t in ipairs(self._timers) do if t == best then table.remove(self._timers, i); break end end
      done[best] = true                                           -- a timer that re-adds itself waits for the next update
      best.fn(self)
    end
  end
  local errs = self._retryErrs
  if errs and #errs > 0 then self._retryErrs = nil; return nil, table.concat(errs, "; ") end
  return true
end

function Project:_retryReport(msg)
  self._retryErrs = self._retryErrs or {}
  local e = self._retryErrs
  e[#e + 1] = msg
end

-- ---------------------------------------------------------------------------------------------------------
-- 8. Notes.  A note stays ON until a note-off reaches its track (patterns in a .sunvox contain their own
--    note-offs; notes you send from code do not), so note() takes an optional duration and noteOff() exists.
--    NOTE: a track is one voice for the whole project, whatever the module: two modules cannot share a track.
--    Auto-allocated tracks come from proj.trackFirst..proj.trackLast (default 8..31, round-robin) so they stay
--    clear of the low tracks that song patterns use.
-- ---------------------------------------------------------------------------------------------------------
local function velRaw(v)
  if v == nil then return 0 end                                  -- 0 = the module's default velocity
  finiteArg(v, "note", "vel", 4)
  v = math.max(0, math.min(1, v))
  return 1 + math.floor(v * 128 + 0.5)                           -- SunVox velocity is 1..129
end

function Project:_allocTrack()
  local first, last = self.trackFirst, self.trackLast
  local n = last - first + 1
  local start = self._nextTrack or first
  for i = 0, n - 1 do
    local t = first + (start - first + i) % n
    if not self._tracks[t] then self._nextTrack = first + (t - first + 1) % n; return t end
  end
  local oldest, ot, oseq                                         -- every track busy: take the longest-held note
  for t = first, last do
    local r = self._tracks[t]
    -- LV07: notes started in the same frame share r.t; the allocation sequence breaks the tie, so a chord
    -- stealing from a full pool takes distinct tracks instead of the one it just stole
    if r and (not ot or r.t < ot or (r.t == ot and (r.seq or 0) < oseq)) then oldest, ot, oseq = t, r.t, (r.seq or 0) end
  end
  self._nextTrack = first + (oldest - first + 1) % n
  return oldest
end

-- Note-off on one track. The note record is dropped only if the engine took the event. true, or nil + message.
function Project:_off(track, m)
  local slot = live(self)
  local rec = self._tracks[track]
  if m == nil then m = rec and rec.module end
  local rc = sendEvent(slot, track, lib.NOTE_OFF, 0, m and (m + 1) or 0, 0, 0)
  if rc ~= 0 then return nil, "sv_send_event (note-off, track " .. track .. ") failed (" .. rc .. ")" end
  self._tracks[track] = nil
  -- LV26: an immediate release ends whatever was sounding. A recorded release clears it only when it commits.
  if not lastRecorded then self._sounding[track] = nil end
  return true
end

--- Play a note on a module. note: "C5" / "F#3" / 1..127 (61 = C5). vel: 0..1 (nil = default). track: nil = auto.
--- duration: seconds until an automatic note-off (needs sunvox.update). Returns the track used.
function Project:note(module, note, vel, track, duration)
  local slot = live(self)
  local m = self:module(module)
  local n = lib.noteNumber(note)
  if track ~= nil and not (isFinite(track) and track >= 0 and track < lib.MAX_TRACKS and track == math.floor(track)) then
    error("track must be an integer 0.." .. (lib.MAX_TRACKS - 1) .. " (higher tracks are silent in SunVox), got " .. tostring(track), 2)
  end
  if duration ~= nil then rangeArg(duration, "note", "duration", 0) end
  if track == nil then track = self:_allocTrack() end
  local rc = sendEvent(slot, track, n, velRaw(vel), m + 1, 0, 0)
  if rc ~= 0 then return nil, "sv_send_event failed (" .. rc .. ")" end
  self._allocSeq = (self._allocSeq or 0) + 1
  local rec = { module = m, note = n, t = self.clock, seq = self._allocSeq }
  self._tracks[track] = rec
  -- LV26: _tracks may already name a note that is only planned. _sounding names the note the engine last started.
  if lastRecorded then rec.planned = true else rec.planned = false; self._sounding[track] = rec end
  if duration then
    afterFor(self, m, duration, function()
      if self._tracks[track] ~= rec then return end
      if not self:_off(track) then                                 -- refused: retry on the following updates
        self._retryOffs = self._retryOffs or {}
        self._retryOffs[#self._retryOffs + 1] = { track = track, rec = rec, tries = 1 }
      end
    end)
  end
  return track
end

--- Release notes. noteOff(module, note) releases the matching note(s) played with proj:note();
--- noteOff(module) all of that module's; noteOff() every note proj:note() has started;
--- noteOff(module, nil, track) one explicit track. Returns how many note-offs were sent, or nil + message if the
--- engine refused one (notes whose off failed stay tracked, so you can retry).
function Project:noteOff(module, note, track)
  live(self)
  if track ~= nil then
    trackArg(track, "noteOff")
    local m = module ~= nil and self:module(module) or nil
    local ok, err = self:_off(track, m)
    if not ok then return nil, err end
    return 1
  end
  local m = module ~= nil and self:module(module) or nil
  local n = note ~= nil and lib.noteNumber(note) or nil
  local hit = {}
  for t, rec in pairs(self._tracks) do
    if (not m or rec.module == m) and (not n or rec.note == n) then hit[#hit + 1] = t end
  end
  local sent, firstErr = 0, nil
  for _, t in ipairs(hit) do
    local ok, err = self:_off(t)
    if ok then sent = sent + 1 else firstErr = firstErr or err end
  end
  if firstErr then return nil, ("%s (%d of %d note-offs sent)"):format(firstErr, sent, #hit) end
  return sent
end

--- Note-off to every module (NOTECMD_ALL_NOTES_OFF): also stops notes started by the song's own patterns.
--- true, or nil + message (note records are kept if the engine refused the command).
function Project:allNotesOff()
  local rc = sendEvent(live(self), 0, lib.ALL_NOTES_OFF, 0, 0, 0, 0)
  if rc ~= 0 then return nil, "sv_send_event (all notes off) failed (" .. rc .. ")" end
  self._tracks = {}
  self._sounding = {}
  return true
end
--- Put every module into standby and clear its buffers (NOTECMD_CLEAN_SYNTHS): cuts reverb/echo tails dead.
--- true, or nil + message (note records are kept if the engine refused the command).
function Project:silence()
  local rc = sendEvent(live(self), 0, lib.CLEAN_SYNTHS, 0, 0, 0, 0)
  if rc ~= 0 then return nil, "sv_send_event (clean synths) failed (" .. rc .. ")" end
  self._tracks = {}
  self._sounding = {}
  return true
end

--- Set the auto-allocation track range. Requires 0 <= first <= last <= 31 (default 8..31).
function Project:setTrackRange(first, last)
  live(self)
  if type(first) ~= "number" or type(last) ~= "number"
      or first ~= math.floor(first) or last ~= math.floor(last)
      or first < 0 or last > lib.MAX_TRACKS - 1 or first > last then
    error(("track range must satisfy 0 <= first <= last <= %d, got %s..%s"):format(
      lib.MAX_TRACKS - 1, tostring(first), tostring(last)), 2)
  end
  self.trackFirst, self.trackLast = first, last
  if not self._nextTrack or self._nextTrack < first or self._nextTrack > last then
    self._nextTrack = first
  end
  return first, last
end

--- How many tracks currently have a note started by proj:note() (sustaining or waiting for auto note-off).
function Project:activeTracks()
  local n = 0
  for _ in pairs(self._tracks) do n = n + 1 end
  return n
end

--- Raw sv_send_event: track, note (1..127, 128 off, 129+ commands), vel (0..129), module (0-based or nil), ctl (0xCCEE), ctl_val.
function Project:send(track, note, vel, module, ctl, ctlVal)
  if track ~= nil then trackArg(track, "send") end
  if note ~= nil then intArg(note, "send", "note", 0, 255) end
  if vel ~= nil then intArg(vel, "send", "vel", 0, 129) end
  if ctl ~= nil then intArg(ctl, "send", "ctl", 0, 0xFFFF) end
  if ctlVal ~= nil then intArg(ctlVal, "send", "ctlVal", 0, 0xFFFF) end
  local m = module ~= nil and (self:module(module) + 1) or 0
  return sendEvent(live(self), track or 0, note or 0, vel or 0, m, ctl or 0, ctlVal or 0)
end

--- Bend a playing note (on `track`) to an exact frequency in Hz (NOTECMD_SET_PITCH). true, or nil + message.
--- Only a note lovevox holds on that track (started with proj:note / noteFreq, not yet released) can be bent:
--- otherwise nil, "bend: no note held on track N" and nothing is sent, because SET_PITCH on an idle track starts
--- the module sounding. To bend notes played by a song's patterns, use proj:send.
function Project:bend(track, hz, module)
  live(self)
  trackArg(track, "bend")
  positiveArg(hz, "bend", "hz")
  local rec = self._tracks[track]
  -- D0b: SET_PITCH on a track with no held note starts the module sounding, with no note-off to follow
  -- (UpBeat's stuck scratch). Only bend a note lovevox holds.
  if not rec then return nil, ("bend: no note held on track %d"):format(track) end
  local m = module ~= nil and self:module(module) or rec.module
  local pitch = math.max(0, math.min(0x7800, math.floor(lib.freqToPitch(hz) + 0.5)))
  local rc = sendEvent(self.slot, track, lib.SET_PITCH, 0, m and (m + 1) or 0, 0, pitch)
  if rc ~= 0 then return nil, "sv_send_event (pitch bend) failed (" .. rc .. ")" end
  return true
end

--- Play a note at an exact frequency in Hz (nearest note number, then pitch-set). Returns the track.
--- If the pitch-set fails: nil, message, track (the note is playing at the nearest semitone on that track).
function Project:noteFreq(module, hz, vel, track, duration)
  positiveArg(hz, "noteFreq", "hz")
  local n = math.max(1, math.min(127, math.floor(lib.freqToNote(hz) + 0.5)))
  local t, err = self:note(module, n, vel, track, duration)
  if not t then return nil, err end
  local ok, berr = self:bend(t, hz, module)
  if not ok then return nil, berr, t end
  return t
end

-- ---------------------------------------------------------------------------------------------------------
-- 9. Events: name a game event once, hang notes/controller moves on it, fire it from your click handler.
--      proj:on("itemClicked", function(proj, x, y) ... end)       -- free-form handler
--      proj:define("itemClicked", { {note="C5", module="Lead", duration=0.3},
--                                   {module="Dist", ctl="Power", ramp=0.2, to=26000, back=1.5, curve="smooth"} })
--      proj:trigger("itemClicked", x, y)
-- ---------------------------------------------------------------------------------------------------------
local ACTION_KEYS = {
  module = 1, note = 1, freq = 1, vel = 1, track = 1, duration = 1, off = 1,
  ctl = 1, value = 1, to = 1, ramp = 1, back = 1, hold = 1, curve = 1, scaled = 1, from = 1,
  play = 1, stop = 1, volume = 1, rewind = 1, fn = 1, delay = 1,
}

local function val(v, self, args)
  if type(v) == "function" then return v(self, unpack(args, 1, args.n)) end
  return v
end

local function runAction(self, a, args)
  if a.fn then a.fn(self, unpack(args, 1, args.n)) end
  if a.play then if a.play == "continue" then self:play() else self:playFromBeginning() end end
  if a.stop then self:stop() end
  if a.rewind ~= nil then self:rewind(val(a.rewind, self, args)) end
  if a.volume ~= nil then self:volume(val(a.volume, self, args)) end
  local mod = val(a.module, self, args)
  if a.off ~= nil then
    local o = val(a.off, self, args)
    self:noteOff(mod, o ~= true and o or nil, a.track)
  end
  if a.freq ~= nil then
    self:noteFreq(mod, val(a.freq, self, args), val(a.vel, self, args), a.track, val(a.duration, self, args))
  elseif a.note ~= nil then
    self:note(mod, val(a.note, self, args), val(a.vel, self, args), a.track, val(a.duration, self, args))
  end
  if a.ctl ~= nil then
    local ctl = val(a.ctl, self, args)
    local target = val(a.to, self, args)
    if target == nil then target = val(a.value, self, args) end
    if target == nil then error("event action on controller '" .. tostring(ctl) .. "' needs value= (or to=)", 0) end
    local scaled = a.scaled
    if a.ramp and a.back then
      self:ctlPulse(mod, ctl, target, a.ramp, a.back, a.curve, { scaled = scaled, hold = a.hold, from = a.from })
    elseif a.ramp then
      self:ctlRamp(mod, ctl, target, a.ramp, a.curve, { scaled = scaled, from = a.from })
    else
      self:ctl(mod, ctl, target, { scaled = scaled })
    end
  end
end

--- Define (or replace) the declarative actions fired by trigger(name). `actions` is a list of action tables
--- (or one action table). Keys: module, note | freq, vel, track, duration, off (note name or true),
--- ctl + value|to, ramp (seconds), back (seconds to return), hold, curve, scaled, from,
--- play (true = from beginning, "continue"), stop, rewind, volume, fn(proj, ...), delay (seconds).
--- Any value may be a function(proj, ...trigger args) returning the value. A `module` field on the list itself is the default.
--- Names are checked now, so typos fail at define time rather than at the first click.
function Project:define(name, actions)
  live(self)
  if type(name) ~= "string" then error("event name must be a string", 2) end
  if type(actions) ~= "table" then error("define(name, actions): actions must be a table", 2) end
  if actions[1] == nil then actions = { actions } end
  local list = {}
  for i, a in ipairs(actions) do
    if type(a) ~= "table" then error(("event '%s' action #%d is not a table"):format(name, i), 2) end
    local copy = {}
    for k, v in pairs(a) do
      if not ACTION_KEYS[k] then
        local ks = {}; for kk in pairs(ACTION_KEYS) do ks[#ks + 1] = kk end; table.sort(ks)
        error(("event '%s' action #%d: unknown key '%s'. Valid keys: %s"):format(name, i, tostring(k), table.concat(ks, ", ")), 2)
      end
      copy[k] = v
    end
    copy.module = copy.module ~= nil and copy.module or actions.module
    local mod = copy.module
    local needsModule = copy.note ~= nil or copy.freq ~= nil or copy.ctl ~= nil or copy.off ~= nil
    if needsModule and mod == nil then error(("event '%s' action #%d needs a module"):format(name, i), 2) end
    if type(mod) ~= "function" and mod ~= nil then
      self:module(mod)
      if type(copy.ctl) ~= "function" and copy.ctl ~= nil then self:ctlIndex(mod, copy.ctl) end
    end
    if copy.note ~= nil and type(copy.note) ~= "function" then lib.noteNumber(copy.note) end
    if copy.curve ~= nil then curveFn(copy.curve) end
    list[i] = copy
  end
  self._defs[name] = list
end
function Project:undefine(name) self._defs[name] = nil end

--- Register a free-form handler fn(proj, ...) for an event name. Returns fn (for off()).
function Project:on(name, fn)
  if type(fn) ~= "function" then error("on(name, fn): fn must be a function", 2) end
  local h = self._handlers[name]
  if not h then h = {}; self._handlers[name] = h end
  h[#h + 1] = fn
  return fn
end
--- Remove one handler (or all handlers of that name if fn is nil).
function Project:off(name, fn)
  if fn == nil then self._handlers[name] = nil; return end
  local h = self._handlers[name]; if not h then return end
  for i = #h, 1, -1 do if h[i] == fn then table.remove(h, i) end end
  if #h == 0 then self._handlers[name] = nil end
end

--- Fire an event: runs the on() handlers, then the define()d actions. Returns how many things ran.
function Project:trigger(name, ...)
  live(self)
  local args = { n = select("#", ...), ... }
  local fired = 0
  local h = self._handlers[name]
  if h then
    local copy = { unpack(h) }
    for _, fn in ipairs(copy) do fn(self, ...); fired = fired + 1 end
  end
  local d = self._defs[name]
  if d then
    for _, a in ipairs(d) do
      local delay = val(a.delay, self, args)
      if delay and delay > 0 then self:after(delay, function() runAction(self, a, args) end)
      else runAction(self, a, args) end
      fired = fired + 1
    end
  end
  return fired
end

--- Names of all events that have handlers or definitions.
function Project:eventNames()
  local seen, out = {}, {}
  for k in pairs(self._handlers) do seen[k] = true end
  for k in pairs(self._defs) do seen[k] = true end
  for k in pairs(seen) do out[#out + 1] = k end
  table.sort(out)
  return out
end

-- ---------------------------------------------------------------------------------------------------------
-- 10. Inspector (for debugging: what modules and controllers does this project really have?)
-- ---------------------------------------------------------------------------------------------------------
--- List of modules: {index, name, type, generator, effect, mute, solo, bypass, x, y, color, finetune, relnote,
--- ctlCount, inputs={module numbers}, outputs={module numbers}}
function Project:getModules()
  local slot = live(self)
  local out = {}
  for i = 0, sv.sv_get_number_of_modules(slot) - 1 do
    local fl = sv.sv_get_module_flags(slot, i)
    if bit.band(fl, 1) ~= 0 then
      local x, y = lib.unpackXY(sv.sv_get_module_xy(slot, i))
      local ft, rel = lib.unpackFinetune(sv.sv_get_module_finetune(slot, i))
      local e = {
        index = i, name = str(sv.sv_get_module_name(slot, i)), type = str(sv.sv_get_module_type(slot, i)),
        generator = bit.band(fl, 2) ~= 0, effect = bit.band(fl, 4) ~= 0, mute = bit.band(fl, 8) ~= 0,
        solo = bit.band(fl, 16) ~= 0, bypass = bit.band(fl, 32) ~= 0, x = x, y = y,
        color = sv.sv_get_module_color(slot, i), finetune = ft, relnote = rel,
        ctlCount = sv.sv_get_number_of_module_ctls(slot, i), inputs = {}, outputs = {},
      }
      local nin, nout = bit.band(bit.rshift(fl, 16), 255), bit.band(bit.rshift(fl, 24), 255)
      local pin, pout = sv.sv_get_module_inputs(slot, i), sv.sv_get_module_outputs(slot, i)
      for j = 0, nin - 1 do if pin ~= nil and pin[j] >= 0 then e.inputs[#e.inputs + 1] = pin[j] end end
      for j = 0, nout - 1 do if pout ~= nil and pout[j] >= 0 then e.outputs[#e.outputs + 1] = pout[j] end end
      out[#out + 1] = e
    end
  end
  return out
end

--- List of a module's controllers (see ctlInfo for the fields).
function Project:getCtls(module)
  local m = self:module(module)
  local out = {}
  for c = 0, sv.sv_get_number_of_module_ctls(live(self), m) - 1 do out[#out + 1] = self:ctlInfo(m, c) end
  return out
end

--- Human-readable listing of everything (all modules, or one module with its controllers).
function Project:dump(module)
  local lines = { ("SunVox project '%s'  slot %d  %d BPM  %d TPL  %d lines"):format(
    self:name(), self.slot, self:bpm(), self:tpl(), self:lengthLines()) }
  local mods = self:getModules()
  local only = module ~= nil and self:module(module) or nil
  local nm = {}; for _, e in ipairs(mods) do nm[e.index] = e.name end
  for _, e in ipairs(mods) do
    if not only or e.index == only then
      local outs = {}; for _, o in ipairs(e.outputs) do outs[#outs + 1] = (nm[o] or "?") .. "#" .. o end
      lines[#lines + 1] = ("module #%d '%s'  (%s%s%s%s)  ->  %s"):format(e.index, e.name, e.type,
        e.generator and ", generator" or "", e.effect and ", effect" or "", e.mute and ", MUTED" or "",
        #outs > 0 and table.concat(outs, ", ") or "(nothing)")
      if only then
        for _, c in ipairs(self:getCtls(e.index)) do
          lines[#lines + 1] = ("    ctl %2d (app %2d)  %-24s %-6s real %d..%d  value %d  scaled %d  shown %d"):format(
            c.index, c.appNumber, "'" .. c.name .. "'", c.type, c.min, c.max, c.value, c.scaled, c.display)
        end
      end
    end
  end
  return table.concat(lines, "\n")
end
function Project:printModules(module) print(self:dump(module)) end
lib.getModules = function(p) return p:getModules() end
lib.getCtls = function(p, m) return p:getCtls(m) end

-- ---------------------------------------------------------------------------------------------------------
-- 11. Graph builder: construct a synth patch in Lua (no .sunvox file needed).
--     Official SunVox 2.1.4 module type names; addModule/connect/removeModule lock automatically
--     and are safe to nest inside withLock / buildGraph.
-- ---------------------------------------------------------------------------------------------------------
lib.MODULE_TYPES = {
  "ADSR", "Amplifier", "Analog generator", "Compressor", "Ctl2Note", "DC Blocker", "Delay",
  "Distortion", "DrumSynth", "EQ", "Echo", "FFT", "FM", "FMX", "Feedback", "Filter", "Filter Pro",
  "Flanger", "GPIO", "Generator", "Glide", "Input", "Kicker", "LFO", "Loop", "MetaModule",
  "Modulator", "MultiCtl", "MultiSynth", "Pitch Detector", "Pitch shifter", "Pitch2Ctl", "Reverb",
  "Sampler", "Smooth", "Sound2Ctl", "SpectraVoice", "Velocity2Ctl", "Vibrato", "Vocal filter",
  "Vorbis player", "WaveShaper",
}
local MODULE_TYPE_CANON = {}
for _, n in ipairs(lib.MODULE_TYPES) do MODULE_TYPE_CANON[n:lower()] = n end

local function moduleTypeList()
  return table.concat(lib.MODULE_TYPES, ", ")
end

local function resolveModuleType(typ)
  if type(typ) ~= "string" or typ == "" then
    error("module type must be a string (e.g. \"Analog generator\", \"Filter Pro\"); got " .. type(typ), 3)
  end
  return MODULE_TYPE_CANON[typ:lower()] or typ
end

local function newModuleError(typ, name, rc)
  return ("sv_new_module failed (code %s) creating '%s' of type '%s'. Valid types: %s"):format(
    tostring(rc), tostring(name), tostring(typ), moduleTypeList())
end

-- A .sunsynth (or wav/ogg/xi/...) from a path, raw bytes, or a LOVE Data object.
local function getModuleData(source)
  if type(source) == "string" then
    local magic = source:sub(1, 4)
    if magic == "SSYN" or magic == "RIFF" or magic == "OggS" or magic == "fLaC" or magic == "FORM"
        or magic == "ID3\3" or #source > 4096 or source:find("\0", 1, true) then
      return source, #source, "memory"
    end
    local l = L()
    if l and l.filesystem and l.filesystem.getInfo(source, "file") then
      local fd, err = l.filesystem.read("data", source)
      if not fd then return nil, err, "unreadable" end
      return fd, fd:getSize(), "file"
    end
    return nil, nil, "path"
  elseif type(source) == "userdata" and source.getPointer then
    return source, source:getSize(), "data"
  end
  return nil, nil, "bad"
end

--- Create a module. Locks automatically (re-entrant). typ is a SunVox type name (case-insensitive).
--- Returns the new module number. Errors with the official type list if the engine rejects the type.
function Project:addModule(modType, name, x, y, z)
  live(self)
  local typ = resolveModuleType(modType)
  name = name or typ
  x, y, z = x or 0, y or 0, z or 0
  intArg(x, "addModule", "x"); intArg(y, "addModule", "y"); intArg(z, "addModule", "z", 0)
  local id = locked(self, function()
    return sv.sv_new_module(self.slot, typ, name, x, y, z)
  end, 2)
  if not id or id < 0 then error(newModuleError(modType, name, id), 2) end
  self:refresh()
  return id
end

--- Load a .sunsynth (or sample) from a path, raw bytes, or a LOVE Data object. Locks, refreshes, returns the module id.
function Project:loadModule(pathOrData, x, y, z)
  live(self)
  x, y, z = x or 0, y or 0, z or 0
  intArg(x, "loadModule", "x"); intArg(y, "loadModule", "y"); intArg(z, "loadModule", "z", 0)
  local data, size, kind = getModuleData(pathOrData)
  if kind == "bad" then
    error("loadModule: expected a path, file contents or a Data object, got " .. type(pathOrData), 2)
  end
  if kind == "unreadable" then
    error("loadModule: could not read " .. tostring(pathOrData) .. ": " .. tostring(size), 2)
  end
  local label = (type(pathOrData) == "string" and #pathOrData < 300 and kind ~= "memory") and pathOrData or "<data>"
  local id = locked(self, function()
    if data then
      local ptr = type(data) == "string" and ffi.cast("void*", data) or ffi.cast("void*", data:getPointer())
      return sv.sv_load_module_from_memory(self.slot, ptr, size, x, y, z)
    end
    return sv.sv_load_module(self.slot, pathOrData, x, y, z)
  end, 2)
  if not id or id < 0 then
    error(("loadModule: could not load '%s' (code %s). %s"):format(label, tostring(id), lib.getLog(300)), 2)
  end
  self:refresh()
  return id
end

-- Forget every piece of Lua-side state that points at module m: ramps, pulses, cached controller writes and
-- names, note records, and delayed work tagged with m (auto note-offs, pulse holds). SunVox reuses freed module
-- numbers, so anything left behind would land on the next module created with that id.
local function invalidateModule(self, m)
  for _, t in ipairs({ self._ramps, self._pulse, self._last }) do
    local drop = {}
    for k in pairs(t) do if math.floor(k / 65536) == m then drop[#drop + 1] = k end end
    for _, k in ipairs(drop) do t[k] = nil end
  end
  self._ctls[m] = nil
  for track, rec in pairs(self._tracks) do if rec.module == m then self._tracks[track] = nil end end
  for i = #self._timers, 1, -1 do if self._timers[i].module == m then table.remove(self._timers, i) end end
end

--- Remove a module by name or id. Refuses to remove Output (module 0). Cancels its ramps, pulses, note records and
--- internal delayed work (auto note-offs, pulse holds); timers you scheduled yourself with after() are left alone.
function Project:removeModule(mod)
  live(self)
  if (type(mod) == "number" and mod == 0) or (type(mod) == "string" and mod:lower() == "output") then
    error("cannot remove the Output module (0)", 2)
  end
  local m = self:module(mod)
  if m == 0 then error("cannot remove the Output module (0)", 2) end
  local rc = locked(self, function()
    return sv.sv_remove_module(self.slot, m)
  end, 2)
  if rc ~= 0 then error(("sv_remove_module failed (code %s) for module %s"):format(tostring(rc), tostring(mod)), 2) end
  invalidateModule(self, m)
  self:refresh()
  return true
end

--- Connect source -> destination. Names or ids, including "Output" / 0. Locks automatically.
function Project:connect(src, dst)
  live(self)
  local s, d = self:module(src), self:module(dst)
  local rc = locked(self, function()
    return sv.sv_connect_module(self.slot, s, d)
  end, 2)
  if rc ~= 0 then
    error(("sv_connect_module failed (code %s) %s -> %s"):format(tostring(rc), tostring(src), tostring(dst)), 2)
  end
  return true
end

--- Disconnect source -> destination. Names or ids, including "Output" / 0. Locks automatically.
function Project:disconnect(src, dst)
  live(self)
  local s, d = self:module(src), self:module(dst)
  local rc = locked(self, function()
    return sv.sv_disconnect_module(self.slot, s, d)
  end, 2)
  if rc ~= 0 then
    error(("sv_disconnect_module failed (code %s) %s -> %s"):format(tostring(rc), tostring(src), tostring(dst)), 2)
  end
  return true
end

-- Controller values from a buildGraph spec. A refused write raises (buildGraph then rolls back).
local function applyCtlMap(self, mod, map, defaultScaled)
  if not map then return end
  for ctl, val in pairs(map) do
    local ok, err
    if type(val) == "table" then
      local v = val[1] or val.value or val.to
      if val.scaled == nil and defaultScaled ~= nil then
        local copy = {}
        for k, x in pairs(val) do copy[k] = x end
        copy.scaled = defaultScaled
        val = copy
      end
      ok, err = self:ctl(mod, ctl, v, val)
    else
      ok, err = self:ctl(mod, ctl, val, defaultScaled ~= nil and { scaled = defaultScaled } or nil)
    end
    if ok == nil then error(("buildGraph: %s.%s: %s"):format(tostring(mod), tostring(ctl), tostring(err)), 0) end
  end
end

local function routeEnds(r)
  if type(r) ~= "table" then
    error("buildGraph: each route must be { src, dst } (or { src = ..., dst = ... })", 3)
  end
  local src = r.src or r.source or r[1]
  local dst = r.dst or r.destination or r.dest or r[2]
  if src == nil or dst == nil then
    error("buildGraph: a route is missing src or dst", 3)
  end
  return src, dst
end

--- Build a whole synth graph in one call. Creates modules and wires them inside a single withLock,
--- refreshes the name cache once, then applies controllers. Returns a map { [name] = moduleId }.
--- scaled = "real" (or any scaled value proj:ctl accepts) sets the units of controller values that do not
--- give their own scaled; a value's own scaled still wins. Default: 0..32768, as in proj:ctl.
---
---   proj:buildGraph({
---     modules = {
---       { name = "Drone", type = "Analog generator", x = -200, y = -100, ctls = { Volume = 11000, Waveform = { 2, scaled = "real" } } },
---       { name = "Patch", file = "assets/organ.sunsynth", x = 0, y = 80 },
---     },
---     routes = { { "Drone", "Output" }, { "Patch", 0 } },   -- also accepts `connections`
---     ctls = { Drone = { Attack = 4000 } },                 -- or a list of { module=, ctl=, value= }
---   })
function Project:buildGraph(spec)
  live(self)
  if type(spec) ~= "table" then error("buildGraph: expected a table { modules, routes, ctls }", 2) end
  local mods = spec.modules or {}
  local routes = spec.routes or spec.connections or {}
  if type(mods) ~= "table" then error("buildGraph: modules must be a list", 2) end
  if type(routes) ~= "table" then error("buildGraph: routes must be a list of { src, dst } pairs", 2) end
  if spec.ctls ~= nil and type(spec.ctls) ~= "table" then error("buildGraph: ctls must be a table", 2) end
  local defaultScaled = spec.scaled
  if defaultScaled ~= nil and not (defaultScaled == true or SCALED[defaultScaled] ~= nil) then
    error("buildGraph: scaled must be 0 (real), 1 (0..32768, default) or 2 (display); got " .. tostring(defaultScaled), 2)
  end

  -- 1. Validate everything that can be checked before the project is touched.
  local seen, existing = {}, {}
  local before = self:getModules()
  local count = sv.sv_get_number_of_modules(self.slot)
  for _, e in ipairs(before) do existing[e.name:lower()] = e.index end
  for i, m in ipairs(mods) do
    if type(m) ~= "table" then error("buildGraph: modules[" .. i .. "] must be a table", 2) end
    if type(m.name) ~= "string" or m.name == "" then
      error("buildGraph: each module needs a name", 2)
    end
    local lo = m.name:lower()
    if seen[lo] then
      error(("buildGraph: duplicate module name '%s'"):format(m.name), 2)
    end
    if existing[lo] then
      error(("buildGraph: a module named '%s' already exists in this project"):format(m.name), 2)
    end
    if lo == "output" then
      error("buildGraph: cannot add a module named 'Output' (module 0 already is)", 2)
    end
    if not (m.type or m.file or m.sunsynth) then
      error(("buildGraph: module '%s' needs a type or a file/sunsynth"):format(m.name), 2)
    end
    if m.type and not (m.file or m.sunsynth) and (type(m.type) ~= "string" or m.type == "") then
      error(("buildGraph: module '%s': type must be a string"):format(m.name), 2)
    end
    for _, k in ipairs({ "x", "y", "z" }) do
      if m[k] ~= nil and not (isFinite(m[k]) and m[k] == math.floor(m[k])) then
        error(("buildGraph: module '%s': %s must be an integer, got %s"):format(m.name, k, tostring(m[k])), 2)
      end
    end
    if m.ctls ~= nil and type(m.ctls) ~= "table" then
      error(("buildGraph: module '%s': ctls must be a table"):format(m.name), 2)
    end
    seen[lo] = true
  end
  local function knownEnd(ref)
    if type(ref) == "number" then return ref == math.floor(ref) and ref >= 0 and ref < count and
      bit.band(sv.sv_get_module_flags(self.slot, ref), 1) ~= 0 end
    if type(ref) ~= "string" then return false end
    local lo = ref:lower()
    return lo == "output" or seen[lo] or existing[lo] ~= nil
  end
  for _, r in ipairs(routes) do
    local src, dst = routeEnds(r)
    for _, e in ipairs({ src, dst }) do
      if not knownEnd(e) then
        error(("buildGraph: route %s -> %s: no module '%s' in the spec or the project"):format(
          tostring(src), tostring(dst), tostring(e)), 2)
      end
    end
  end
  -- Module files are read now, outside the engine lock.
  local fileData = {}
  for _, m in ipairs(mods) do
    local file = m.file or m.sunsynth
    if file then
      local data, size, kind = getModuleData(file)
      if kind == "bad" then
        error(("buildGraph: module '%s': file must be a path, file contents or a Data object"):format(m.name), 2)
      elseif kind == "unreadable" then
        error(("buildGraph: module '%s': could not read %s: %s"):format(m.name, tostring(file), tostring(size)), 2)
      end
      fileData[m] = data or file                -- data in memory, or an OS path for sv_load_module
    end
  end
  local linked = {}                               -- links that already existed between existing modules
  for _, e in ipairs(before) do for _, o in ipairs(e.outputs) do linked[e.index .. ">" .. o] = true end end

  -- 2. Build, remembering what was created so a failure can be undone.
  local ids, created, newLinks = {}, {}, {}
  local isNew = {}
  local ok, err = pcall(function()
    locked(self, function()
      for _, m in ipairs(mods) do
        local id
        if fileData[m] then
          id = self:loadModule(fileData[m], m.x, m.y, m.z)
          created[#created + 1] = id; isNew[id] = true
          -- keep the name the spec asked for (the file may have brought its own)
          if str(sv.sv_get_module_name(self.slot, id)) ~= m.name then
            sv.sv_set_module_name(self.slot, id, m.name)
            self:refresh()
          end
        else
          id = self:addModule(m.type, m.name, m.x, m.y, m.z)
          created[#created + 1] = id; isNew[id] = true
        end
        ids[m.name] = id
      end
      for _, r in ipairs(routes) do
        local src, dst = routeEnds(r)
        local s0, d0 = self:module(src), self:module(dst)
        self:connect(s0, d0)
        if not isNew[s0] and not isNew[d0] and not linked[s0 .. ">" .. d0] then newLinks[#newLinks + 1] = { s0, d0 } end
      end
    end, 1)
    self:refresh()
    for _, m in ipairs(mods) do
      if m.ctls then applyCtlMap(self, m.name, m.ctls, defaultScaled) end
    end
    local extra = spec.ctls
    if type(extra) == "table" then
      if extra[1] then
        for _, item in ipairs(extra) do
          local v = item.value or item.to or item[3]
          if item.scaled == nil and defaultScaled ~= nil then
            local copy = {}
            for k, x in pairs(item) do copy[k] = x end
            copy.scaled = defaultScaled
            item = copy
          end
          local cok, cerr = self:ctl(item.module or item[1], item.ctl or item[2], v, item)
          if cok == nil then error("buildGraph: " .. tostring(cerr), 0) end
        end
      else
        for mod, map in pairs(extra) do applyCtlMap(self, mod, map, defaultScaled) end
      end
    end
  end)
  if ok then return ids end

  -- 3. Roll back: links this call added between existing modules, then the modules it created.
  local removed, cleanupFailed = 0, {}
  if self._h then
    local lok = pcall(locked, self, function()
      for _, l in ipairs(newLinks) do
        if sv.sv_disconnect_module(self.slot, l[1], l[2]) ~= 0 then
          cleanupFailed[#cleanupFailed + 1] = ("link %d -> %d"):format(l[1], l[2])
        end
      end
      for i = #created, 1, -1 do
        if sv.sv_remove_module(self.slot, created[i]) == 0 then
          invalidateModule(self, created[i]); removed = removed + 1
        else
          cleanupFailed[#cleanupFailed + 1] = ("module #%d"):format(created[i])
        end
      end
    end, 1)
    if not lok then cleanupFailed[#cleanupFailed + 1] = "the engine lock" end
    self:refresh()
  end
  local note = ("buildGraph rolled back %d of %d module(s)"):format(removed, #created)
  if #cleanupFailed > 0 then note = note .. "; cleanup failed for " .. table.concat(cleanupFailed, ", ") end
  error(("%s (%s; rollback undoes the modules and links it added, not controller values)"):format(tostring(err), note), 2)
end


-- ---------------------------------------------------------------------------------------------------------
-- 10. Patterns (D0b). Thin wrappers over the sv_*pattern* calls, for building or exporting .sunvox songs.
--    Pattern numbers are 0-based slot numbers; a slot is empty when it holds no pattern (lines == 0).
--    Tracks and lines inside a pattern are 0-based, as in SunVox. Structural edits (new, clone, remove,
--    rename, move, resize, mute) run under the slot lock.
-- ---------------------------------------------------------------------------------------------------------
local PATTERN_NOTE_OFF = 128

-- A pattern number that holds a pattern. Bad numbers and empty slots are programmer mistakes: error().
local function patternArg(self, pat, fn)
  local slot = live(self)
  intArg(pat, fn, "pattern", 0, nil, 4)                   -- through patternArg: blame the public caller's line
  if pat >= sv.sv_get_number_of_patterns(slot) or sv.sv_get_pattern_lines(slot, pat) <= 0 then
    error(("%s: pattern %s is empty or does not exist (a slot holds a pattern when its line count is > 0)"):format(fn, tostring(pat)), 3)
  end
  return slot
end

local function patternInt(v, fn, name, lo, hi)
  intArg(v, fn, name, lo, hi, 4)                       -- through patternInt: blame the public caller's line
  return v
end

--- Create a pattern. proj:newPattern{ tracks = 4, lines = 32, x = 0, y = 0, name = "...", iconSeed = 0 }
--- or proj:newPattern(tracks, lines[, opts]) with the same opts (tracks/lines in opts are ignored then).
--- tracks defaults to 4, lines to 32. Returns the new pattern number, or nil, err if the lock or the engine fails.
function Project:newPattern(tracks, lines, opts)
  live(self)
  if type(tracks) == "table" and lines == nil then tracks, lines, opts = nil, nil, tracks end
  if opts ~= nil and type(opts) ~= "table" then error("newPattern: opts must be a table", 2) end
  opts = opts or {}
  tracks = tracks or opts.tracks or 4
  lines = lines or opts.lines or 32
  patternInt(tracks, "newPattern", "tracks", 1)
  patternInt(lines, "newPattern", "lines", 1)
  local x, y = opts.x or 0, opts.y or 0
  patternInt(x, "newPattern", "x"); patternInt(y, "newPattern", "y")
  local seed = opts.iconSeed or 0
  patternInt(seed, "newPattern", "iconSeed")
  if opts.name ~= nil and type(opts.name) ~= "string" then error("newPattern: name must be a string", 2) end
  local id, err = self:withLock(function()
    return sv.sv_new_pattern(self.slot, -1, x, y, tracks, lines, seed, opts.name)
  end)
  if id == nil and err then return nil, err end
  if id < 0 then return nil, "sv_new_pattern failed (" .. tostring(id) .. ")" end
  return id
end

--- Copy pattern `pat` to a new pattern at x, y (default 0, 0). Returns the new pattern number, or nil, err.
function Project:clonePattern(pat, x, y)
  patternArg(self, pat, "clonePattern")
  x, y = x or 0, y or 0
  patternInt(x, "clonePattern", "x"); patternInt(y, "clonePattern", "y")
  local id, err = self:withLock(function()
    if sv.sv_get_pattern_lines(self.slot, pat) <= 0 then return -1 end
    return sv.sv_new_pattern(self.slot, pat, x, y, 0, 0, 0, nil)
  end)
  if id == nil and err then return nil, err end
  if id < 0 then return nil, "sv_new_pattern (clone) failed (" .. tostring(id) .. ")" end
  return id
end

--- Remove a pattern. true, or nil, err.
function Project:removePattern(pat)
  patternArg(self, pat, "removePattern")
  local rc, err = self:withLock(function() return sv.sv_remove_pattern(self.slot, pat) end)
  if rc == nil and err then return nil, err end
  if rc ~= 0 then return nil, "sv_remove_pattern failed (" .. tostring(rc) .. ")" end
  return true
end

--- Number of pattern slots, empty ones included.
function Project:patternCount()
  return sv.sv_get_number_of_patterns(live(self))
end

--- Pattern number with this name, or nil if none has it.
function Project:findPattern(name)
  local slot = live(self)
  if type(name) ~= "string" then error("findPattern: name must be a string, got " .. type(name), 2) end
  local id = sv.sv_find_pattern(slot, name)
  if id < 0 then return nil end
  return id
end

--- { id, name, x, y, tracks, lines, muted } for a pattern.
function Project:patternInfo(pat)
  local slot = patternArg(self, pat, "patternInfo")
  local muted, err = self:withLock(function() return sv.sv_pattern_mute(slot, pat, -1) end)   -- -1: query only
  if muted == nil and err then return nil, err end
  return {
    id = pat,
    name = str(sv.sv_get_pattern_name(slot, pat)),
    x = sv.sv_get_pattern_x(slot, pat),
    y = sv.sv_get_pattern_y(slot, pat),
    tracks = sv.sv_get_pattern_tracks(slot, pat),
    lines = sv.sv_get_pattern_lines(slot, pat),
    muted = muted == 1,
  }
end

local function patternEdit(self, pat, fn, call)
  patternArg(self, pat, fn)
  local rc, err = self:withLock(function() return call(self.slot) end)
  if rc == nil and err then return nil, err end
  if rc < 0 then return nil, fn .. " failed (" .. tostring(rc) .. ")" end
  return true
end

--- Rename a pattern. true, or nil, err.
function Project:setPatternName(pat, name)
  if type(name) ~= "string" then error("setPatternName: name must be a string, got " .. type(name), 2) end
  return patternEdit(self, pat, "setPatternName", function(slot) return sv.sv_set_pattern_name(slot, pat, name) end)
end

--- Move a pattern on the timeline. true, or nil, err.
function Project:setPatternXY(pat, x, y)
  patternInt(x, "setPatternXY", "x"); patternInt(y, "setPatternXY", "y")
  return patternEdit(self, pat, "setPatternXY", function(slot) return sv.sv_set_pattern_xy(slot, pat, x, y) end)
end

--- Resize a pattern. SunVox only grows patterns: a smaller tracks or lines value leaves that side as it is.
--- Returns the resulting tracks, lines, or nil, err.
function Project:setPatternSize(pat, tracks, lines)
  patternArg(self, pat, "setPatternSize")
  patternInt(tracks, "setPatternSize", "tracks", 1)
  patternInt(lines, "setPatternSize", "lines", 1)
  local rc, err = self:withLock(function() return sv.sv_set_pattern_size(self.slot, pat, tracks, lines) end)
  if rc == nil and err then return nil, err end
  if rc < 0 then return nil, "sv_set_pattern_size failed (" .. tostring(rc) .. ")" end
  return sv.sv_get_pattern_tracks(self.slot, pat), sv.sv_get_pattern_lines(self.slot, pat)
end

--- Mute (true) or unmute (false) a pattern. Returns the previous state (true = was muted), or nil, err.
function Project:mutePattern(pat, mute)
  if mute == nil then mute = true end
  if type(mute) ~= "boolean" then error("mutePattern: mute must be true or false, got " .. type(mute), 2) end
  patternArg(self, pat, "mutePattern")
  local prev, err = self:withLock(function() return sv.sv_pattern_mute(self.slot, pat, mute and 1 or 0) end)
  if prev == nil and err then return nil, err end
  if prev < 0 then return nil, "sv_pattern_mute failed (" .. tostring(prev) .. ")" end
  return prev == 1
end

-- Cell coordinates inside a pattern.
local function cellArgs(self, pat, track, line, fn)
  local slot = patternArg(self, pat, fn)
  patternInt(track, fn, "track", 0)
  patternInt(line, fn, "line", 0)
  if track >= sv.sv_get_pattern_tracks(slot, pat) or line >= sv.sv_get_pattern_lines(slot, pat) then
    error(("%s: cell track %d, line %d is outside pattern %d (%d tracks x %d lines)"):format(
      fn, track, line, pat, sv.sv_get_pattern_tracks(slot, pat), sv.sv_get_pattern_lines(slot, pat)), 3)
  end
  return slot
end

local PATTERN_EVENT_KEYS = { note = true, vel = true, module = true, ctl = true, ctlVal = true }

--- Write a pattern cell. ev = { note, vel, module, ctl, ctlVal }; a field left out (nil) stays unchanged.
--- note: "C5" / 1..127, 0 to clear, 128 or "off" for a note-off, 129..255 for a note command.
--- vel: 0..129 (SunVox's pattern velocity; 0 = default). module: a name or 0-based id (Output = 0), or false to
--- clear it. ctl: 0..65535 (0xCCEE), ctlVal: 0..65535 (0xXXYY). true, or nil, err.
function Project:setPatternEvent(pat, track, line, ev)
  local slot = cellArgs(self, pat, track, line, "setPatternEvent")
  if type(ev) ~= "table" then error("setPatternEvent: ev must be a table { note, vel, module, ctl, ctlVal }", 2) end
  for k in pairs(ev) do
    if not PATTERN_EVENT_KEYS[k] then
      error("setPatternEvent: unknown event key '" .. tostring(k) .. "'. Valid keys: ctl, ctlVal, module, note, vel", 2)
    end
  end
  local nn, vv, mm, cc, xx = -1, -1, -1, -1, -1
  if ev.note ~= nil then
    if ev.note == "off" then nn = PATTERN_NOTE_OFF
    elseif type(ev.note) == "number" and ev.note == math.floor(ev.note) and (ev.note == 0 or ev.note >= 128 and ev.note <= 255) then
      nn = ev.note
    else nn = lib.noteNumber(ev.note) end
  end
  if ev.vel ~= nil then vv = patternInt(ev.vel, "setPatternEvent", "vel", 0, 129) end
  if ev.module ~= nil then
    if ev.module == false then mm = 0
    else
      local ok, m = pcall(self.module, self, ev.module)
      if not ok then error((tostring(m):gsub("^.-:%d+: ", "")), 2) end
      mm = m + 1
    end
  end
  if ev.ctl ~= nil then cc = patternInt(ev.ctl, "setPatternEvent", "ctl", 0, 0xFFFF) end
  if ev.ctlVal ~= nil then xx = patternInt(ev.ctlVal, "setPatternEvent", "ctlVal", 0, 0xFFFF) end
  local rc = sv.sv_set_pattern_event(slot, pat, track, line, nn, vv, mm, cc, xx)
  if rc ~= 0 then return nil, "sv_set_pattern_event failed (" .. tostring(rc) .. ")" end
  return true
end

--- Read a pattern cell: { note, vel, module, ctl, ctlVal }. module is the 0-based module id, or nil when the
--- cell names no module.
function Project:getPatternEvent(pat, track, line)
  local slot = cellArgs(self, pat, track, line, "getPatternEvent")
  local mm = sv.sv_get_pattern_event(slot, pat, track, line, 2)
  return {
    note = sv.sv_get_pattern_event(slot, pat, track, line, 0),
    vel = sv.sv_get_pattern_event(slot, pat, track, line, 1),
    module = mm > 0 and (mm - 1) or nil,
    ctl = sv.sv_get_pattern_event(slot, pat, track, line, 3),
    ctlVal = sv.sv_get_pattern_event(slot, pat, track, line, 4),
  }
end

-- ---------------------------------------------------------------------------------------------------------
-- Scope (D0b): the waveform a module last produced.
-- ---------------------------------------------------------------------------------------------------------
local scopeBuf, scopeCap = nil, 0

--- Waveform of a module's output, as SunVox last rendered it. samples: how many to read (default 256).
--- channel: 0 = left (default), 1 = right. buf: an int16_t buffer of at least `samples` to fill; without it a
--- shared buffer is used, which the next scope() call overwrites. Returns buf, n (n = samples written, which can
--- be fewer than asked, or 0), or nil, err.
function Project:scope(module, samples, channel, buf)
  local slot = live(self)
  local okm, m = pcall(self.module, self, module)
  if not okm then error((tostring(m):gsub("^.-:%d+: ", "")), 2) end
  samples = samples or 256
  intArg(samples, "scope", "samples", 1)
  channel = channel or 0
  intArg(channel, "scope", "channel", 0, 1)
  if buf ~= nil then
    -- LuaJIT: ffi.istype("int16_t*", vla) is false, so check the ctype name (short = int16_t)
    local ct = type(buf) == "cdata" and tostring(ffi.typeof(buf)) or ""
    if ct:sub(1, 13) ~= "ctype<short [" then
      error("scope: buf must be an int16_t array (ffi.new('int16_t[?]', samples)), got " .. type(buf), 2)
    end
    if ffi.sizeof(buf) < samples * 2 then
      error(("scope: buf holds %d bytes, less than %d samples x 2"):format(ffi.sizeof(buf), samples), 2)
    end
  else
    if not scopeBuf or scopeCap < samples then
      scopeCap = samples
      scopeBuf = ffi.new("int16_t[?]", samples)
    end
    buf = scopeBuf
  end
  local n = tonumber(sv.sv_get_module_scope2(slot, m, channel, buf, samples))
  return buf, n or 0
end

return lib
