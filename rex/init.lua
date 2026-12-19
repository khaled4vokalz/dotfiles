-- Rex config: key bindings ported from ../wezterm/03-keys.lua
--
-- The WezTerm leader is CTRL+f, so every LEADER binding is a Rex key sequence
-- that starts with ctrl+f (written "ctrl+f>key").
-- WezTerm workspaces correspond to Rex sessions.
--
-- Check:  rex config check
-- Apply:  rex config reload

-- ---------------------------------------------------------------------------
-- Leader passthrough
-- ---------------------------------------------------------------------------
-- ctrl+f now only starts a sequence, so press it twice to send a real ctrl+f
-- (vim page-down, readline forward-char).
rex.bind("ctrl+f>ctrl+f", "pane.send_key", { key = "ctrl+f" })

-- ---------------------------------------------------------------------------
-- Tabs
-- ---------------------------------------------------------------------------
-- Rename tab (WezTerm CTRL|SHIFT E -> PromptInputLine + set_title)
rex.bind("ctrl+shift+e", "client.tab.rename")

-- New tab (WezTerm LEADER|CTRL c -> SpawnTab)
rex.bind("ctrl+f>ctrl+c", "client.tab.new")

-- Reorder tabs (WezTerm CTRL|SHIFT [ / ] -> MoveTabRelative -1 / +1)
rex.bind("ctrl+shift+[", "client.tab.move.backward")
rex.bind("ctrl+shift+]", "client.tab.move.forward")

-- Leader + 1..9 jumps to that tab (WezTerm ActivateTab(i-1); Rex index is 1-based)
for i = 1, 9 do
	rex.bind("ctrl+f>" .. i, "client.tab.goto", { index = i })
end

-- ---------------------------------------------------------------------------
-- Panes: split
-- ---------------------------------------------------------------------------
rex.bind("ctrl+f>v", "pane.split", { direction = "right" }) -- SplitHorizontal
rex.bind("ctrl+f>s", "pane.split", { direction = "down" }) -- SplitVertical

-- ---------------------------------------------------------------------------
-- Panes: navigate (vim keys after leader)
-- ---------------------------------------------------------------------------
rex.bind("ctrl+f>h", "pane.focus", { direction = "left" })
rex.bind("ctrl+f>j", "pane.focus", { direction = "down" })
rex.bind("ctrl+f>k", "pane.focus", { direction = "up" })
rex.bind("ctrl+f>l", "pane.focus", { direction = "right" })

-- ---------------------------------------------------------------------------
-- Panes: resize (same amounts as WezTerm AdjustPaneSize)
-- ---------------------------------------------------------------------------
rex.bind("ctrl+shift+h", "pane.resize", { direction = "left", amount = 3 })
rex.bind("ctrl+shift+j", "pane.resize", { direction = "down", amount = 2 })
rex.bind("ctrl+shift+k", "pane.resize", { direction = "up", amount = 2 })
rex.bind("ctrl+shift+l", "pane.resize", { direction = "right", amount = 3 })

-- ---------------------------------------------------------------------------
-- Panes: close / zoom / copy mode
-- ---------------------------------------------------------------------------
rex.bind("ctrl+f>c", "pane.close") -- CloseCurrentPane
rex.bind("ctrl+f>z", "pane.zoom") -- TogglePaneZoomState
rex.bind("ctrl+shift+space", "pane.copy_mode.enter") -- ActivateCopyMode

-- ---------------------------------------------------------------------------
-- Sessions (WezTerm workspaces)
-- ---------------------------------------------------------------------------
-- Pick a session (WezTerm LEADER L -> launcher FUZZY|WORKSPACES,
-- and LEADER n -> smart_workspace_switcher, minus its zoxide directory list)
rex.bind("ctrl+f>shift+l", "session.switch")
rex.bind("ctrl+f>n", "session.switch")

-- Cycle sessions (WezTerm LEADER [ -> SwitchWorkspaceRelative(1), ] -> (-1))
rex.bind("ctrl+f>[", "session.next")
rex.bind("ctrl+f>]", "session.previous")

-- Kill the whole session (WezTerm LEADER K -> utils.kill_workspace)
rex.bind("ctrl+f>shift+k", "session.close")

-- ---------------------------------------------------------------------------
-- Quote selection into an agent prompt (claude, opencode, agy, ...)
-- ---------------------------------------------------------------------------
-- Select text in a pane, press ctrl+f>q (or run "Quote Selection" from the
-- palette). A small box opens at the mouse; type a comment and press Enter.
-- The pane gets this pasted at its cursor:
--
--   > selected line 1
--   > selected line 2
--
--   your comment
--
-- Insert vs. send:
--   QUOTE_ENTER_SENDS = false -> Enter inserts, Cmd+Enter inserts and sends
--   QUOTE_ENTER_SENDS = true  -> Enter inserts and sends, Cmd+Enter inserts
--   The action's `send` argument overrides the setting, e.g.
--   rex.bind("ctrl+f>shift+q", "quote_selection", { send = false })
--
-- Rex copies a selection to the clipboard as soon as it's made (like WezTerm),
-- and Lua can't read the selection itself, so the quote is the clipboard.
-- The popup previews it; Esc if it's not what you meant to quote.
-- The box is a tiny Swift helper (quote-popup/), rebuilt on first use after
-- its source changes; if it can't be built, the Rex palette prompt is used
-- (no Cmd+Enter there, so it follows the setting).

local QUOTE_ENTER_SENDS = true
local QUOTE_SEND_DELAY = "0.1" -- seconds between the paste and Enter, so the
--                                 program sees Enter as a separate keystroke

local HOME = os.getenv("HOME")
local QUOTE_POPUP = HOME .. "/.config/rex/bin/rex-quote-popup"
local QUOTE_POPUP_SRC = HOME .. "/.config/rex/quote-popup/QuotePopup.swift"
local TERMINAL = "com.superlogical.terminal"

local function clipboard_get()
	local r = rex.exec({ "/usr/bin/pbpaste" })
	return (r and r.ok) and r.stdout or ""
end

local function split_lines(text)
	local lines = {}
	for line in (text .. "\n"):gmatch("(.-)\r?\n") do
		lines[#lines + 1] = (line:gsub("%s+$", ""))
	end
	return lines
end

-- "> "-prefix each line, dropping surrounding blank lines and common indent.
local function quote_block(text)
	local lines = split_lines(text)
	while #lines > 0 and lines[1] == "" do table.remove(lines, 1) end
	while #lines > 0 and lines[#lines] == "" do table.remove(lines) end

	local indent = nil
	for _, l in ipairs(lines) do
		if l ~= "" then
			local n = #l:match("^%s*")
			if indent == nil or n < indent then indent = n end
		end
	end

	local out = {}
	for _, l in ipairs(lines) do
		out[#out + 1] = (l == "") and ">" or ("> " .. l:sub((indent or 0) + 1))
	end
	return table.concat(out, "\n")
end

-- Build the helper if it's missing or older than its source.
local function ensure_popup()
	local have = rex.exec({ "/bin/test", "-x", QUOTE_POPUP }).ok
	if have and not rex.exec({ "/bin/test", QUOTE_POPUP_SRC, "-nt", QUOTE_POPUP }).ok then
		return true
	end
	rex.exec({ "/bin/mkdir", "-p", HOME .. "/.config/rex/bin" })
	local r = rex.exec({ "/usr/bin/swiftc", "-O", "-o", QUOTE_POPUP, QUOTE_POPUP_SRC }, { timeout = 300 })
	return (r ~= nil and r.ok) or have
end

-- Returns comment (possibly ""), send (boolean); or nil if cancelled.
local function ask_comment(selection, enter_sends)
	local lines, head = split_lines(selection), {}
	for i = 1, math.min(4, #lines) do head[i] = lines[i] end
	local preview = table.concat(head, "\n")

	if ensure_popup() then
		local argv = { QUOTE_POPUP }
		if enter_sends then argv[#argv + 1] = "--enter-sends" end
		argv[#argv + 1] = preview
		local r = rex.exec(argv, { timeout = 900 })
		if r and r.code == 0 then return r.stdout, enter_sends end
		if r and r.code == 2 then return r.stdout, not enter_sends end -- Cmd+Enter
		if r and r.code == 1 then return nil end -- Esc / clicked away
	end

	local comment = rex.ui.input({
		title = "Comment on quote",
		placeholder = preview:sub(1, 80),
		confirm = enter_sends and "Send" or "Insert",
	})
	if comment == nil then return nil end
	return comment, enter_sends
end

rex.action({
	name = "quote_selection",
	title = "Quote Selection",
	description = "Quote the selected text into the pane's prompt with a comment",
	keywords = "quote reply claude opencode agent prompt",
	args = { send = "boolean?" },
	run = function(ctx, args)
		local selection = clipboard_get()
		if selection:match("^%s*$") then
			return "nothing selected"
		end

		local enter_sends = QUOTE_ENTER_SENDS
		if args and args.send ~= nil then enter_sends = args.send end

		local comment, send = ask_comment(selection, enter_sends)
		if comment == nil then
			return "cancelled"
		end

		local text = quote_block(selection) .. "\n\n" .. comment
		local _, err = rex.call("block.event", {
			session_id = ctx.session_id,
			block_id = ctx.block_id,
			event = { type = "paste", payload = { text = text } },
		})
		if err then error(err, 0) end

		if send then
			rex.exec({ "/bin/sleep", QUOTE_SEND_DELAY })
			local _, werr = rex.block.call(TERMINAL, "write", { block_id = ctx.block_id, data = "\r" })
			if werr then error(werr, 0) end
		end
		return send and "sent" or "inserted"
	end,
})

rex.bind("ctrl+f>q", "quote_selection")

-- ---------------------------------------------------------------------------
-- Not ported (no Rex counterpart, or Rex already does it)
-- ---------------------------------------------------------------------------
-- SHIFT Enter -> SendString "\x1b\r" (newline in Claude Code):
--   Rex sends a distinct shift+enter that Claude Code already reads as a newline.
--   If that stops working, uncomment:
-- rex.bind("shift+enter", "pane.send_key", { key = "alt+enter" })
--
-- CTRL|SHIFT S / R -> resurrect.wezterm save/restore: Rex keeps sessions itself.
-- ALT l            -> launcher FUZZY|TABS: no fuzzy tab launcher in Rex.
-- LEADER p         -> switch_to_prev_workspace: no "last used session" action.
-- LEADER t         -> "monitoring" workspace running btop: not ported.
