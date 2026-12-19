-- Minimal plugin loader for Rex, in the spirit of wezterm.plugin.require.
--
--   local plugin = require("plugin")
--   plugin.require("git@github.com:me/rex-thing.git", { ref = "v1.0" }).setup({})
--   plugin.require("~/code/rex-thing").setup({}) -- local checkout, for development
--
-- A plugin is a git repo with lua/<module>/init.lua (or lua/<module>.lua).
-- <module> defaults to the repo name with "-" turned into "_".
--
-- Cost: Rex loads init.lua once at server start and on each config reload, not
-- per session or tab. An installed plugin is just a file check plus a local
-- require; git only runs to install a missing plugin, or when you run
-- "Update Plugins" from the palette.
--
-- A plugin that fails to install or load is replaced by a stub whose functions
-- do nothing, so the rest of the config still loads. "Update Plugins" lists
-- the failure.

local M = {
	dir = os.getenv("HOME") .. "/.local/share/rex/plugins",
	plugins = {},
}

local HOME = os.getenv("HOME")
local GIT = "/usr/bin/git"
-- Fail instead of waiting for a password prompt nobody can see.
local GIT_ENV = { GIT_TERMINAL_PROMPT = "0", GIT_SSH_COMMAND = "ssh -o BatchMode=yes" }

local function exists(path)
	local f = io.open(path, "r")
	if f then f:close() end
	return f ~= nil
end

local function git(args, timeout)
	local argv = { GIT }
	for _, a in ipairs(args) do argv[#argv + 1] = a end
	local r, err = rex.exec(argv, { env = GIT_ENV, timeout = timeout or 120 })
	if r == nil then return false, err end
	if not r.ok then return false, (r.stderr ~= "" and r.stderr or r.stdout):gsub("%s+$", "") end
	return true, r.stdout
end

local function name_of(spec)
	local name = spec:gsub("/+$", ""):match("([^/:]+)$") or spec
	return (name:gsub("%.git$", ""))
end

-- Calling anything on a failed plugin does nothing and returns the stub, so
-- plugin.require(...).setup({...}) still works.
local function stub()
	local s
	s = setmetatable({}, { __index = function() return function() return s end end })
	return s
end

local function fetch(p)
	local ok, err = git({ "-C", p.dir, "fetch", "--depth", "1", "origin", p.ref or "HEAD" })
	if not ok then return false, err end
	return git({ "-C", p.dir, "checkout", "-q", "--detach", "FETCH_HEAD" })
end

local function define_update_action()
	rex.action({
		name = "plugin_update",
		title = "Update Plugins",
		description = "Pull every plugin loaded with plugin.require, then reload the config",
		category = "Plugins",
		run = function()
			local items = {}
			for _, p in ipairs(M.plugins) do
				local status
				if p.is_local then
					status = "local checkout, not updated"
				else
					local ok, err = fetch(p)
					local _, rev = git({ "-C", p.dir, "log", "-1", "--format=%h %s" })
					status = ok and ("at " .. (rev or ""):gsub("%s+$", "")) or ("update failed: " .. tostring(err))
				end
				if p.error then status = "load failed: " .. p.error .. " | " .. status end
				items[#items + 1] = { id = p.name, title = p.name, subtitle = status, icon = "package" }
			end
			rex.call("server.config_reload", {})
			if #items > 0 then
				rex.ui.pick({ title = "Plugins updated, config reloaded", items = items })
			end
		end,
	})
end

function M.require(spec, opts)
	opts = opts or {}
	if #M.plugins == 0 then define_update_action() end

	local is_local = spec:match("^[/~]") ~= nil
	local p = {
		name = name_of(spec),
		spec = spec,
		ref = opts.ref,
		is_local = is_local,
	}
	p.dir = is_local and spec:gsub("^~", HOME) or (opts.dir or (M.dir .. "/" .. p.name))
	M.plugins[#M.plugins + 1] = p

	if not is_local and not exists(p.dir .. "/.git/HEAD") then
		rex.exec({ "/bin/mkdir", "-p", M.dir })
		local args = { "clone", "-q", "--depth", "1" }
		if p.ref then
			args[#args + 1] = "--branch"
			args[#args + 1] = p.ref
		end
		args[#args + 1] = spec
		args[#args + 1] = p.dir
		local ok, err = git(args)
		if not ok then
			p.error = "clone failed: " .. tostring(err)
			return stub()
		end
	end

	local lua = p.dir .. "/lua"
	package.path = lua .. "/?.lua;" .. lua .. "/?/init.lua;" .. package.path

	local module = opts.module or p.name:gsub("-", "_")
	local ok, mod = pcall(require, module)
	if not ok then
		p.error = tostring(mod)
		return stub()
	end
	return mod
end

return M
