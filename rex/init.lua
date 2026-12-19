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
