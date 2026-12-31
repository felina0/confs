-- roguh's vis configuration

-- TODO simple version of https://github.com/rhysd/committia.vim/tree/master/autoload ?


-- Load standard vis module, providing parts of the Lua API
require('vis')

vis.events.subscribe(vis.events.INIT, function(win)
    -- Semicolon is the same as colon
    vis:map(vis.modes.NORMAL, ';', ':')

    -- Alias shell redirection commands
    -- These won't work in VISUAL since they're taken by other mappings
    -- TODO force a mapping?
    vis:map(vis.modes.NORMAL | vis.modes.VISUAL_LINE, '|', ':|')
    vis:map(vis.modes.NORMAL | vis.modes.VISUAL_LINE, '<', ':<')
    vis:map(vis.modes.NORMAL | vis.modes.VISUAL_LINE, '>', ':>')

    vis:map(vis.modes.NORMAL, '`', ':lint')
    vis:map(vis.modes.NORMAL, '~', ':fix')

    vis:map(vis.modes.NORMAL, 'z=', function()
        vis:feedkeys('<C-w>e')
        vis:feedkeys('<C-w>w')
    end)

    vis:map(vis.modes.NORMAL, 'z=', function()
        vis:feedkeys('<C-w>e')
        vis:feedkeys('<C-w>w')
    end)

    -- Type current UTC time using Python
    vis:command_register("pt", function(argv, force, win, selection, range)
        -- This command used to be a hideous Python one-liner
        -- vis:feedkeys(':<python -c "import datetime; print(datetime.datetime.utcnow().isoformat(), end=\'\')"')
        vis:feedkeys(':<TZ=UTC date --iso-8601=seconds')
    end, "Insert 8601 UTC timestamp with seconds")

    -- The famous ctrl-P for finding files
    vis:map(vis.modes.NORMAL, '<C-p>', ':fzf<Enter>')
    -- Search text in files
    vis:map(vis.modes.NORMAL, '<C-f>', ':grep<Enter>')

    -- Paste from system clipboard with vis-clipboard
    -- vis:map(vis.modes.NORMAL, '<C-v>', '"+p')
    -- vis:map(vis.modes.INSERT, '<C-v>', '<Escape>"+pi')
    vis:map(vis.modes.NORMAL, '<C-v>', function() vis:feedkeys(':>vis-clipboard --paste<Enter>') end)
    vis:map(vis.modes.INSERT, '<Escape><C-v>', function() vis:feedkeys(':>vis-clipboard --paste<Enter>') end)

    -- Put selection content into system clipboard
    vis:map(vis.modes.VISUAL_LINE, '<C-c>', function() vis:feedkeys(':>vis-clipboard --copy<Enter>') end)
    -- TODO this doesn't work with multiple cursors, just gets last selection
    vis:map(vis.modes.VISUAL, '<C-c>', function() vis:feedkeys(':>vis-clipboard --copy<Enter>') end)
end)

vis.events.subscribe(vis.events.WIN_OPEN, function(win)
    -- Per window configuration options.
    vis:command('set shell sh') -- a barebones shell that should have no extra config/outputs
    vis:command('set numbers on')
    vis:command('set autoindent')
    vis:command('set cursorline on')
    -- TODO only ignore case if search string is all lowercase
    vis:command('set ignorecase on')

    -- Python formatting settings
    vis:command('set colorcolumn 79')
    vis:command('set tabwidth 4')
    vis:command('set expandtab on')

    local lang = 'en_US'
    vis:command('set spelllang ' .. lang)
    --vis:info('Spellchecking language is now ' .. lang .. '. F7 to activate; Ctrl-W W for sugggestions.')
end)

vis_autoreload = {}
vis_autoreload.timer = vis:communicate('periodic-autoreload', 'exec sh -c "while sleep 2 && echo; do :; done"')

vis.events.subscribe(vis.events.PROCESS_RESPONSE, function(name)
    local win = vis.win
    if name ~= 'periodic-autoreload' or not win or vis.mode ~= vis.modes.NORMAL then return end
    if not win.file.path or win.file.modified then return end

    local disk  = io.open(win.file.path, 'rb')
    if not disk then return end

    -- Skip files over 1MB
    if disk:seek('end') > 1 * 1024 * 1024 then disk:close() return end
    disk:seek('set')

    local text = disk:read('*a')
    disk:close()
    if not text or text == win.file:content(0, win.file.size) then return end

    local pos = win.selection.pos or 0
    if vis:command('e') then
        win.selection.pos = math.min(pos, win.file.size)
        vis:info("Reloaded after changes detected " .. win.file.name)
    end
end)

vis.events.subscribe(vis.events.INIT, function()
    -- Load plugins with require(), download if necessary
    cursor_pos = require_if_exists('https://github.com/erf/vis-cursors', 'vis-cursors') or {}
    lint = require_if_exists('https://github.com/rnpnr/vis-lint', 'vis-lint') or {}
    backup = require_if_exists('https://github.com/roguh/vis-backup', 'vis-backup', 'backup') or {}
    shebang = require_if_exists('https://github.com/e-zk/vis-shebang', 'vis-shebang') or {}
    -- Forked from 'https://gitlab.com/muhq/vis-spellcheck'
    -- This plugin will use enchant, enchant-2, aspell, or hunspell in that order
    spellcheck = require_if_exists('https://gitlab.com/muhq/vis-spellcheck', 'vis-spellcheck') or {}

    spellcheck.default_lang = "en_US"

    -- A global variable for configuring vis-shebang
    shebangs = {
        ["#!/bin/sh"] = "bash",
        ["#!/bin/bash"] = "bash",
        ["#!/usr/bin/env python3"] = "python",
        ["#!/usr/bin/env python"] = "python",
    }

    -- Configure backup plugin
    backup.time_format = "%H-%M-%S"
    -- This will create the directory
    backup.set_directory(os.getenv("HOME") .. "/tmp/vis-backups")
    backup.get_fname = backup.entire_path_with_double_percentage_signs_and_timestamp

	lint.linters["yaml"] = {"yamllint -"}
	lint.linters["go"] = {"go vet", "staticcheck"} -- These work on PWD, not stdin
	lint.linters["python"] = {
	   -- "black --check -", "isort --check -",
	   "pylint --from-stdin visfile",
	   "mypy /dev/stdin",
	}

end)

vis.events.subscribe(vis.events.WIN_OPEN, function(win)
	if not cursor_pos or not cursor_pos.read then return end
	cursors = cursor_pos.read()
	local path = cursor_pos.path_of(win)
	local pos = path and cursors[path]
	if pos then
		win.selection.pos = pos
		vis:feedkeys("zz")
	end
end)

function file_exists(name)
   local fileobj = io.open(name, "r")
   if fileobj ~= nil
   then io.close(fileobj) return true
   else return false
   end
end

-- Search file contents, open the match at its line
vis:command_register('grep', function()
    local pipe = io.popen([[ag --nocolor --nogroup --hidden --ignore .git . | \
        fzf --delimiter : --nth 3.. --header 'ENTER open at line' \
            --preview 'vat {1}' --preview-window '+{2}-/2']])
    local path, line = (pipe:read('*l') or ''):match('^(.-):(%d+):')
    pipe:close()
    if path then
        -- :e refuses to drop unsaved edits, so split instead
        local open = vis.win.file.modified and 'split' or 'e'
        vis:command(string.format("%s '%s'", open, path))
        vis.win.selection:to(tonumber(line), 1)
    end
    vis:feedkeys('<vis-redraw>')
    return true
end, 'Search file contents with fzf')

-- Copied with love from
-- https://git.sr.ht/~mcepl/vis-fzf-open/tree/master/item/init.lua
fzf_config = {}
fzf_config.fzf_path = [[FZF_DEFAULT_COMMAND='ag -l --nocolor --hidden --ignore .git -g ""' fzf]]
fzf_config.fzf_args = "--preview 'vat {+}'"
fzf_config.default_terminal = "kitty"

-- Use ctrl-s or ctrl-v to open the chosen file in a (v)split window
-- Use ctrl-n for a new terminal or ctrl-t for a new kitty tab
vis:command_register("fzf", function(argv, force, win, selection, range)
    local in_kitty = os.getenv("KITTY_WINDOW_ID")
    local command = string.gsub([[
            $fzf_path \
                --header="ENTER open  CTRL-s split  CTRL-v vsplit  CTRL-n$kitty_help" \
                --expect="ctrl-s,ctrl-v,ctrl-n,ctrl-t" \
                $fzf_args $args
        ]],
        '%$([%w_]+)', {
            fzf_path=fzf_config.fzf_path,
            fzf_args=fzf_config.fzf_args,
            kitty_help=in_kitty and "  CTRL-t kitty tab" or "",
            args=table.concat(argv, " ")
        }
    )

    local file = io.popen(command)
    local output = {}
    for line in file:lines() do
        table.insert(output, line)
    end
    local success, msg, status = file:close()

    if status == 0 then
        local action = 'e'
        local launch

        if     output[1] == 'ctrl-s' then action = 'split'
        elseif output[1] == 'ctrl-v' then action = 'vsplit'
        elseif output[1] == 'ctrl-n' then launch = 'setsid -f ' .. fzf_config.default_terminal .. ' -e vis '
        -- Kitty prompts me because it doesn't know the real password
        elseif output[1] == 'ctrl-t' then launch = 'kitten @ --password=vis-fzf launch --type=tab --cwd "$PWD" vis '
        end

        if launch then
            local path = "'" .. output[2]:gsub("'", "'\\''") .. "'" -- escape-hell
            if not os.execute(launch .. path .. ' >/dev/null 2>&1') then
                vis:info('fzf-open: failed to run ' .. launch .. ' SELECTED_FILE')
            end
        else
            vis:feedkeys(string.format(":%s '%s'<Enter>", action, output[2]))
        end
    elseif status == 1 then
        vis:info(
            string.format(
                "fzf-open: No match. Command %s exited with return value %i.",
                command, status
            )
        )
    elseif status == 2 then
        vis:info(
            string.format(
                "fzf-open: Error. Command %s exited with return value %i.",
                command, status
            )
        )
    elseif status == 130 then
        vis:info(
            string.format(
                "fzf-open: Interrupted. Command %s exited with return value %i",
                command, status
            )
        )
    else
        vis:info(
            string.format(
                "fzf-open: Unknown exit status %i. command %s exited with return value %i",
                status, command, status
            )
        )
    end

    vis:feedkeys("<vis-redraw>")

    return true;
end, "Select file to open with fzf")

-- Use + and - to shift selection (:x)
-- Use , to reverse
vis:map(vis.modes.VISUAL, ',', function(keys)
        local ranges = {}
        local contents = {}
        for selection in vis.win:selections_iterator() do
                table.insert(ranges, selection.range)
                table.insert(contents, vis.win.file:content(selection.range))
        end
        for source = 1, #ranges do
                local target = #ranges - source + 1
                vis.win.file:delete(ranges[target])
                vis.win.file:insert(ranges[target].start, contents[source])
        end
        vis.win.selections = {}
        vis.mode = vis.modes.NORMAL
        vis:feedkeys("<vis-redraw>")
end, "reverse selections")

function run_command(command)
    return io.popen(command):read('*a'):gsub('\n', '')
end

-- Based on https://github.com/erf/vis-title/blob/master/init.luoa
function set_title(fname)
    -- ruh roh printf input sanitization
    local full_title = 'vis ' ..
      run_command('projectname.sh') ..
      ' ' .. (fname and fname:gsub("(%%)", "%%%%") or fname or '') ..
      ' ' .. run_command('echo $(hostname)')

    vis:command(string.format(":!printf '\\033]0;%s\\007'", full_title))
end

vis.events.subscribe(vis.events.WIN_OPEN, function(win)
    set_title(win.file.name or '[No Name]')
end)

vis.events.subscribe(vis.events.FILE_SAVE_POST, function(file, path)
    set_title(file.name)
end)

-- For loading plugins
function require_if_exists(repo, directory, initfile)
  initfile = initfile or 'init'
  local name = directory .. '/' .. initfile
  local location = os.getenv("HOME") .. "/.config/vis/"
  local plugin_location = location .. directory

  if os.rename(plugin_location, plugin_location) == nil then
    run_command('cd ' .. location .. ' && git clone ' .. repo .. ' ' .. plugin_location)
    vis:message('Installed plugin from repo: ' .. repo .. ' in ' .. location)
  end

  return require(name)
end

-- PURTT COLORS
purty_colors_now = function(a, b, c, d)
    local light_mode = true
    if light_mode then
        -- vis:command('set theme light-16')
        return null
    else
        -- vis:command('set theme solarized')
        return null
    end
end

vis.events.subscribe(vis.events.INIT, purty_colors_now)
vis.events.subscribe(vis.events.WIN_OPEN, purty_colors_now)

-- Register user lexer directory so vis finds ~/.config/vis/lexers/org.lua etc.
vis.events.subscribe(vis.events.INIT, function()
    local user_lexers = os.getenv('HOME') .. '/.config/vis/lexers'
    local prop = vis.lexers.property
    if prop then
        prop['scintillua.lexers'] = user_lexers .. ';' .. prop['scintillua.lexers']
    end
end)

-- Org-mode styles missing from or overriding the default theme.
vis.events.subscribe(vis.events.INIT, function()
    local l = vis.lexers

    -- Inline formatting
    l.STYLE_UNDERLINE     = 'underlined'
    l.STYLE_STRIKETHROUGH = 'fore:blue,italics'
    l.STYLE_CODE          = 'fore:red,bold'

    -- Rainbow headings: warm→cool hierarchy, bold+underlined per user preference.
    -- h1 most urgent (red), descends to h6 (magenta).
    l.STYLE_HEADING_H1 = 'fore:red,bold,underlined'
    l.STYLE_HEADING_H2 = 'fore:yellow,bold,underlined'
    l.STYLE_HEADING_H3 = 'fore:green,bold,underlined'
    l.STYLE_HEADING_H4 = 'fore:cyan,bold,underlined'
    l.STYLE_HEADING_H5 = 'fore:blue,bold,underlined'
    l.STYLE_HEADING_H6 = 'fore:magenta,bold,underlined'

    -- Leading stars before the last one: near-invisible on dark terminals
    -- (fore:black = ANSI color 0, same as typical dark background).
    l.STYLE_ORG_GHOST = 'fore:black,bold'

    -- Completed tasks: italic+blue, deliberately quieter than TODO yellow.
    l.STYLE_ORG_DONE = 'fore:blue,italics'
end)

-- https://gitlab.com/muhq/vis-lspc ? Might slow vis down too much

-- Reminders:
-- :x/.../ c/.../        is   %s/.../.../ (g?)
-- It even leaves you multiple cursors at each replacement for further refinement!

-- :r                    is   :read
-- No, I didn't figure out how to alias it

-- :!command %           is   :<command $vis_filename
-- Why vis, why. TODO alias somehow? fork vis?

-- :sort is now :|sort
-- Or use my alias:    :| is |   in most modes

-- Move around windows with Ctrl-W hjkl, no arrow keys
-- TODO alias arrow keys for switching windows

-- > and < in VISUAL modify indentation

-- Ctrl-n C-n is TAB for autocomplete

