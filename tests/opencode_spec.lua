---@module 'luassert'

local Procs = require("sidekick.cli.procs")
local Session = require("sidekick.cli.session")
local Util = require("sidekick.util")
local unix = vim.fn.has("win32") == 0

describe("opencode live session discovery", function()
  local restores
  local backend
  local original_procs_new
  local ps_calls

  before_each(function()
    restores = {}
    ps_calls = 0
    original_procs_new = Procs.new
    local function stub(tbl, key, value)
      local previous = tbl[key]
      tbl[key] = value
      restores[#restores + 1] = function()
        tbl[key] = previous
      end
    end

    -- Capture the actual backend without registering it globally, even on
    -- hosts without lsof. Never inspect or launch a real process.
    stub(Session, "register", function(name, value)
      assert.are.equal("opencode", name)
      backend = value
    end)
    local has = vim.fn.has
    stub(vim.fn, "has", function(feature)
      return feature == "win32" and 0 or has(feature)
    end)
    local executable = vim.fn.executable
    stub(vim.fn, "executable", function(name)
      return name == "lsof" and 1 or executable(name)
    end)
    stub(vim.api, "nvim_get_proc", function(pid)
      return {
        name = pid == 106 and "other" or "opencode",
        pid = pid,
        ppid = pid == 101 and 1 or 50,
      }
    end)
    local args = {
      [101] = "/usr/local/bin/opencode serve --service",
      [102] = "opencode --port 30102",
      [103] = "opencode serve --service-test",
      [104] = "opencode --prompt serve --service",
      -- PID 105's command could not be read; keep the old behavior.
      [106] = "other",
      [107] = "opencode serve --service --port 30107",
      [108] = "opencode serve --service=false",
      [109] = "opencode serve",
    }
    stub(Util, "exec", function(cmd)
      if cmd[1] == "ps" then
        ps_calls = ps_calls + 1
        local lines = { "PID PPID ARGS" }
        for pid, command in pairs(args) do
          lines[#lines + 1] = ("%d %d %s"):format(pid, pid == 101 and 1 or 50, command)
        end
        return lines
      end
      assert.are.equal("lsof", cmd[1])
      return {
        "p101",
        "n127.0.0.1:30101",
        "p102",
        "n127.0.0.1:30102",
        "p103",
        "n127.0.0.1:30103",
        "p104",
        "n127.0.0.1:30104",
        "p105",
        "n127.0.0.1:30105",
        "p106",
        "n127.0.0.1:30106",
        "p107",
        "n127.0.0.1:30107",
        "p108",
        "n127.0.0.1:30108",
        "p109",
        "n127.0.0.1:30109",
      }
    end)

    stub(Procs, "new", function()
      return {
        get = function(_, pid)
          return args[pid] and { cmd = args[pid] } or nil
        end,
      }
    end)
    stub(Procs, "cwd", function(pid)
      return "/fixture/" .. pid
    end)
    stub(Procs, "pids", function(pid)
      return { pid }
    end)
    dofile(vim.uv.cwd() .. "/sk/cli/opencode.lua")
  end)

  after_each(function()
    for i = #restores, 1, -1 do
      restores[i]()
    end
  end)

  it("excludes the detached v2 service while retaining real and unknown sessions", function()
    local sessions = backend.sessions()
    table.sort(sessions, function(a, b)
      return a.pid < b.pid
    end)
    local pids = vim.tbl_map(function(session)
      return session.pid
    end, sessions)
    assert.are.same({ 102, 103, 104, 105, 108, 109 }, pids)
    assert.are.same({
      id = "opencode-102",
      pid = 102,
      tool = "opencode",
      cwd = "/fixture/102",
      port = 30102,
      pids = { 102 },
      mux_session = "102",
      base_url = "http://localhost:30102",
    }, sessions[1])
  end)

  it("reads process arguments once and filters through the real ps parser", function()
    if not unix or vim.fn.executable("ps") ~= 1 then
      return MiniTest.skip("POSIX ps is not available")
    end
    Procs.new = original_procs_new
    local sessions = backend.sessions()
    table.sort(sessions, function(a, b)
      return a.pid < b.pid
    end)
    assert.are.same(
      { 102, 103, 104, 105, 108, 109 },
      vim.tbl_map(function(session)
        return session.pid
      end, sessions)
    )
    assert.are.equal(1, ps_calls)
  end)
end)
