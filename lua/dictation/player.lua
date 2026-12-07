-- One background mpv, driven over its JSON IPC socket.
local config = require("dictation.config")

local M = {}

local state = {} -- proc, pipe, socket, loading (url), loaded (url), clip (what to play), speed

local function notify_error(message)
  vim.schedule(function()
    vim.notify("Dictation: " .. message, vim.log.levels.ERROR)
  end)
end

local function send(...)
  if state.pipe then
    state.pipe:write(vim.json.encode({ command = { ... } }) .. "\n")
  end
end

local function start_clip()
  local clip = state.clip
  -- Clear the old end first: seeking past it would count as reaching the end.
  send("set_property", "end", "none")
  send("seek", clip.start or 0, "absolute+exact")
  if clip.stop then
    send("set_property", "end", tostring(clip.stop))
  end
  send("set_property", "speed", state.speed or config.options.speed)
  send("set_property", "pause", false)
end

local function load_clip()
  state.loaded, state.loading = nil, state.clip.url
  send("set_property", "end", "none")
  send("set_property", "pause", true)
  send("loadfile", state.clip.url, "replace")
end

local function on_event(event)
  if event.event == "file-loaded" then
    state.loaded, state.loading = state.loading, nil
    start_clip()
  elseif event.event == "end-file" and event.reason == "error" then
    state.loaded, state.loading = nil, nil
    notify_error("cannot play the audio (" .. (event.file_error or "unknown error") .. ")")
  end
end

local function connect(current, attempt)
  local pipe = assert(vim.uv.new_pipe(false))
  pipe:connect(current.socket, function(err)
    if state ~= current then
      pipe:close()
      return
    end
    if err then
      pipe:close()
      if attempt >= 60 then
        notify_error("mpv did not start")
        return
      end
      vim.defer_fn(function()
        if state == current then
          connect(current, attempt + 1)
        end
      end, 50)
      return
    end
    current.pipe = pipe
    local buffer = ""
    pipe:read_start(function(read_err, chunk)
      if read_err or not chunk or state ~= current then
        return
      end
      buffer = buffer .. chunk
      while true do
        local line, rest = buffer:match("^([^\n]*)\n(.*)$")
        if not line then
          break
        end
        buffer = rest
        local ok, message = pcall(vim.json.decode, line)
        if ok and message.event then
          on_event(message)
        end
      end
    end)
    load_clip()
  end)
end

local function spawn()
  local current = { clip = state.clip, speed = state.speed, socket = vim.fn.tempname() .. ".sock" }
  state = current
  local cmd = {
    config.options.mpv,
    "--no-config",
    "--no-terminal",
    "--no-video",
    "--idle=yes",
    "--keep-open=yes",
    "--ytdl-format=bestaudio/best",
    "--input-ipc-server=" .. current.socket,
  }
  vim.list_extend(cmd, config.options.mpv_args)
  local ok, proc = pcall(vim.system, cmd, {}, function()
    if state == current then
      if current.pipe then
        current.pipe:close()
      end
      state = { speed = current.speed }
    end
  end)
  if not ok then
    state = { speed = current.speed }
    notify_error("cannot start mpv; is it installed?")
    return
  end
  current.proc = proc
  connect(current, 1)
end

---@param clip { url: string, start: number?, stop: number? }
function M.play(clip)
  state.clip = clip
  if not state.proc then
    spawn()
  elseif not state.pipe or state.loading == clip.url then
    return -- still starting or loading: the newest clip plays once ready
  elseif state.loaded == clip.url then
    start_clip()
  else
    load_clip()
  end
end

function M.speed()
  return state.speed or config.options.speed
end

function M.set_speed(value)
  state.speed = math.max(0.5, math.min(2, math.floor(value * 20 + 0.5) / 20))
  send("set_property", "speed", state.speed)
  return state.speed
end

function M.stop()
  local old = state
  state = { speed = old.speed }
  if old.pipe then
    old.pipe:close()
  end
  if old.proc then
    old.proc:kill("sigterm")
    vim.fn.delete(old.socket)
  end
end

return M
