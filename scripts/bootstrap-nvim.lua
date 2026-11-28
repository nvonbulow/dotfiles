-- Run only managed modules, never the user's normal init or an editor session.
local stage = 'arguments'
local tempdir
local lock_snapshots = {}

local function read_file(path)
  local file, err = io.open(path, 'rb')
  assert(file, 'Cannot read ' .. path .. ': ' .. tostring(err))
  local bytes = file:read '*a'
  file:close()
  return bytes
end

local function cleanup()
  if tempdir then
    vim.fn.delete(tempdir, 'rf')
    tempdir = nil
  end
end

local function check_original_locks()
  for path, bytes in pairs(lock_snapshots) do
    assert(read_file(path) == bytes, 'Original lock changed: ' .. path)
  end
end

local function fail(err)
  local intact, lock_error = pcall(check_original_locks)
  cleanup()
  io.stderr:write('Neovim bootstrap [' .. stage .. ']: ' .. tostring(err) .. '\n')
  if not intact then io.stderr:write(tostring(lock_error) .. '\n') end
  vim.cmd 'cquit 1'
end

local function run(command)
  local result = vim.system(command, { text = true }):wait(120000)
  assert(result.code == 0, table.concat(command, ' ') .. ' failed: ' .. (result.stderr or '') .. (result.stdout or ''))
  return vim.trim(result.stdout or '')
end

local function main()
  assert(#arg == 1 and (arg[1] == 'plugins' or arg[1] == 'tools'), 'Usage: nvim --headless -u NONE -l scripts/bootstrap-nvim.lua plugins|tools')
  local mode = arg[1]
  stage = 'lock preflight'
  vim.o.loadplugins = true
  local config = vim.fn.stdpath 'config'
  local lazypath = vim.fn.stdpath 'data' .. '/lazy/lazy.nvim'
  assert(vim.fn.isdirectory(lazypath) == 1, 'Missing native Lazy checkout: ' .. lazypath .. '; run mise bootstrap')
  vim.opt.runtimepath:prepend(config)
  vim.opt.runtimepath:prepend(lazypath)

  local lockpath = config .. '/lazy-lock.json'
  assert(vim.fn.filereadable(lockpath) == 1, 'Missing deployed lock: ' .. lockpath .. '; run mise bootstrap')
  local lockbytes = read_file(lockpath)
  lock_snapshots[lockpath] = lockbytes
  local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
  local source_lock = root .. '/home/.config/nvim/lazy-lock.json'
  lock_snapshots[source_lock] = read_file(source_lock)
  assert(lockbytes == lock_snapshots[source_lock], 'Deployed lock differs from ' .. source_lock .. '; redeploy with mise bootstrap')
  local lock = vim.json.decode(lockbytes)
  assert(type(lock) == 'table' and type(lock['lazy.nvim']) == 'table', 'Invalid deployed Lazy lock: ' .. lockpath)
  for name, entry in pairs(lock) do
    assert(type(entry) == 'table' and type(entry.commit) == 'string' and #entry.commit == 40 and entry.commit:match('^%x+$'), 'Invalid lock commit for ' .. name)
  end

  tempdir = vim.fn.tempname()
  assert(vim.fn.mkdir(tempdir, 'p') == 1, 'Cannot create temporary lock directory: ' .. tempdir)
  local temporary_lock = tempdir .. '/lazy-lock.json'
  local file = assert(io.open(temporary_lock, 'wb'))
  assert(file:write(lockbytes))
  assert(file:close())

  local function check_tasks()
    for name, plugin in pairs(require('lazy.core.config').plugins) do
      for _, task in ipairs(plugin._.tasks or {}) do
        assert(not task:has_errors(), name .. ': ' .. task:output())
      end
    end
  end

  local function check_plugins(require_ready)
    local lazy_config = require 'lazy.core.config'
    for _, notification in ipairs(lazy_config.spec.notifs) do
      assert(notification.level < vim.log.levels.ERROR, notification.msg)
    end
    for name, plugin in pairs(lazy_config.plugins) do
      if not plugin._.is_local then
        assert(lock[name], 'Configured plugin is missing from original lock: ' .. name)
        if require_ready then
          assert(plugin._.installed, 'Missing plugin ' .. name .. '; run mise bootstrap plugins before tools')
          local head = run { 'git', '-C', plugin.dir, 'rev-parse', 'HEAD' }
          assert(head == lock[name].commit, name .. ' is not at its locked commit; run mise bootstrap')
        end
      elseif lock[name] and not plugin.virtual then
        -- Native Lazy itself can be classified as local by its resolved path.
        assert(run { 'git', '-C', plugin.dir, 'rev-parse', 'HEAD' } == lock[name].commit, name .. ' differs from its locked commit')
      end
    end
  end

  -- Lazy emits this after every spec expansion, before installing missing plugins.
  -- Abort inside the callback: editor autocmd errors alone need not stop setup.
  vim.api.nvim_create_autocmd('User', {
    pattern = 'LazyPlugins',
    callback = function()
      local ok, err = xpcall(function() check_plugins(mode == 'tools') end, debug.traceback)
      if not ok then fail(err) end
    end,
  })

  stage = mode .. ': Lazy setup'
  local options = {
    spec = require 'config.plugins',
    lockfile = temporary_lock,
    install = { missing = mode == 'plugins' },
    checker = { enabled = false },
    change_detection = { enabled = false },
    -- The locked Lazy runner only records subprocess failures when capture is on.
    headless = { process = false },
    -- Bootstrap must not import a project-local .lazy.lua from the caller's cwd.
    local_spec = false,
  }
  if mode == 'plugins' then options.defaults = { lazy = true } end
  require('lazy').setup(options)
  check_tasks()
  check_plugins(mode == 'tools')

  if mode == 'plugins' then
    stage = 'plugins: locked restoration'
    require('lazy.manage').restore { wait = true, show = false }
    check_tasks()
    check_plugins(true)
    return
  end

  stage = 'tools: Mason registry'
  local provision = require 'config.provision'
  local tools = provision.tools()
  require('mason').setup {}
  local installer = require 'mason-tool-installer'
  installer.setup {
    ensure_installed = tools,
    auto_update = false,
    run_on_start = false,
    integrations = { ['mason-lspconfig'] = false, ['mason-null-ls'] = false, ['mason-nvim-dap'] = false },
  }
  local registry = require 'mason-registry'
  local refreshed, refresh_success = false, false
  registry.refresh(function(success)
    refresh_success = success
    refreshed = true
  end)
  assert(vim.wait(600000, function() return refreshed end, 50), 'Mason registry refresh timed out')
  assert(refresh_success, 'Mason registry refresh failed')

  stage = 'tools: Mason installation'
  local completed, install_failure = false, nil
  vim.api.nvim_create_autocmd('User', {
    pattern = 'MasonToolsUpdateCompleted',
    once = true,
    callback = function() completed = true end,
  })
  for _, name in ipairs(tools) do
    local package = registry.get_package(name)
    package:once('install:failed', function(err)
      install_failure = name .. ': installation failed: ' .. vim.inspect(err)
    end)
  end
  installer.check_install(false, false)
  local finished = vim.wait(600000, function() return completed or install_failure ~= nil end, 50)
  assert(not install_failure, install_failure)
  assert(finished and completed, 'Mason installation timed out')

  stage = 'tools: Mason executable verification'
  local bin = require('mason.settings').current.install_root_dir .. '/bin/'
  for _, name in ipairs(tools) do
    assert(registry.get_package(name):is_installed(), 'Mason package is not installed: ' .. name)
    local executable = bin .. name
    assert(vim.fn.executable(executable) == 1, 'Mason executable is missing or not executable: ' .. executable)
    if name ~= 'xcode-build-server' then run { executable, '--version' } end
  end

  stage = 'tools: Tree-sitter installation'
  local installed = require('nvim-treesitter').install(provision.parsers):wait(600000)
  assert(installed == true, 'Tree-sitter installation failed or timed out')
  -- The site directory may not have existed when Neovim cached runtime paths.
  -- Refresh discovery after the first parser installation creates it.
  local parser_dir = require('nvim-treesitter.config').get_install_dir 'parser'
  vim.opt.runtimepath:prepend(vim.fs.dirname(parser_dir))
  stage = 'tools: Tree-sitter parser verification'
  for _, parser in ipairs(provision.parsers) do
    local loaded, load_error = vim.treesitter.language.add(parser)
    assert(loaded, (load_error or ('Cannot load Tree-sitter parser: ' .. parser))
      .. '; parser directory: ' .. parser_dir .. '; runtimepath: ' .. vim.o.runtimepath)
  end
end

local ok, err = xpcall(main, debug.traceback)
if not ok then fail(err) end
local intact, lock_error = pcall(check_original_locks)
if not intact then fail(lock_error) end
cleanup()
vim.cmd 'qa!'
