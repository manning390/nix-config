local function test()
	local lze = require("lze")
	assert(not package.loaded.lazy, "lazy.nvim must not be loaded")
	for _, name in ipairs({ "wrd-nvim", "nvim-test" }) do
		assert(lze.state(name) == nil, "disabled plugin must not have a lze spec: " .. name)
		assert(
			#vim.fn.globpath(vim.o.packpath, "pack/*/opt/" .. name, false, true) == 0,
			"disabled plugin must not be installed: " .. name
		)
	end
	assert(vim.g.colors_name == "nord", "theme must load at startup")
	assert(package.loaded["config.lsp"], "LSP configuration must run at startup")
	assert(package.loaded["config.treesitter"], "Treesitter configuration must run at startup")
	assert(not package.loaded.telescope, "keymaps must not eagerly load Telescope")
	assert(not package.loaded.harpoon, "keymaps must not eagerly load Harpoon")
	for _, name in ipairs({ "comment.nvim", "vim-pasta", "lualine.nvim", "harpoon2", "nvim-web-devicons" }) do
		assert(lze.state(name) == true, "plugin must wait for its UI/dependency trigger: " .. name)
	end
	assert(not package.loaded.cmp, "completion must wait until InsertEnter")
	assert(not package.loaded.dap, "debugger must remain deferred")
	assert(lze.state("conform.nvim") == true, "formatting must remain deferred")

	-- Plain startup plugins need only a Nix package, not a generated lze spec.
	for _, name in ipairs({
		"vim-abolish",
		"vim-eunuch",
		"vim-repeat",
		"vim-rhubarb",
		"vim-sleuth",
		"vim-speeddating",
		"vim-unimpaired",
		"mkdir.nvim",
		"leap.nvim",
	}) do
		assert(
			#vim.fn.globpath(vim.o.packpath, "pack/*/start/" .. name, false, true) > 0,
			"missing startup package: " .. name
		)
		assert(lze.state(name) == nil, "native startup package must not have a lze spec: " .. name)
	end
	assert(vim.g.loaded_abolish == 1 and vim.g.loaded_eunuch == 1, "native startup scripts must run")
	assert(vim.fn.maparg("<Plug>(leap)", "n") ~= "", "Leap must define its jump target")
	assert(vim.fn.maparg("s", "n") == "<Plug>(leap)", "Leap must preserve the custom jump binding")
	assert(
		vim.fn.maparg("<C-" .. vim.g.keymaps.h .. ">", "n"):find("TmuxNavigateLeft", 1, true),
		"navigation must preserve the configured keyboard layout"
	)
	assert(
		vim.fn.maparg("]m", "n", false, true).desc == "Treesitter: goto_next_start @function.outer",
		"native plugins must preserve Treesitter mappings"
	)

	-- Every spec must correspond to an installed optional package.
	local seen = {}
	for _, spec in ipairs(require("config.plugin-specs")) do
		local name = spec[1]
		assert(not seen[name], "duplicate spec: " .. name)
		seen[name] = true
		assert(#vim.fn.globpath(vim.o.packpath, "pack/*/opt/" .. name, false, true) > 0, "missing package: " .. name)
	end

	local telescope = require("telescope")
	if vim.fn.has("wsl") == 1 then
		assert(require("browser_bookmarks.config").values.url_open_command == "wsl-open")
		assert(vim.fn.executable("wsl-open") == 1, "WSL bookmark opener must be installed")
	end
	assert(lze.state("telescope.nvim") == false, "require must trigger Telescope setup")
	for _, name in ipairs({ "fzf", "emoji", "live_grep_args", "bookmarks", "githubcoauthors", "git_worktree" }) do
		assert(telescope.extensions[name], "missing Telescope extension: " .. name)
	end
	local worktree_extension = telescope.extensions.git_worktree
	assert(type(worktree_extension.git_worktree) == "function", "worktree picker export must be singular")
	assert(type(worktree_extension.create_git_worktree) == "function", "worktree create export must be available")

	-- Exercise the deferred mappings against the extension's actual exported names.
	local function check_worktree_mapping(lhs, method)
		local mapping = vim.fn.maparg(lhs, "n", false, true)
		assert(type(mapping.callback) == "function", "worktree mapping must use a Lua callback: " .. lhs)
		local original = worktree_extension[method]
		local called = false
		worktree_extension[method] = function()
			called = true
		end
		local ok, err = pcall(mapping.callback)
		worktree_extension[method] = original
		assert(ok, err)
		assert(called, "worktree mapping must call " .. method)
	end
	check_worktree_mapping("'gw", "create_git_worktree")

	-- The SWITCH hook must move a file buffer to the corresponding path in the
	-- newly selected worktree. Use only a temporary directory and test buffer.
	local worktree_hooks = require("git-worktree.hooks")
	local temp_root = vim.fn.tempname()
	local previous_path = temp_root .. "/previous"
	local next_path = temp_root .. "/next"
	local source_file = previous_path .. "/nested/sample.lua"
	local target_file = next_path .. "/nested/sample.lua"
	vim.fn.mkdir(previous_path .. "/nested", "p")
	vim.fn.mkdir(next_path .. "/nested", "p")
	vim.fn.writefile({ "previous" }, source_file)
	vim.fn.writefile({ "next" }, target_file)
	local original_buffer = vim.api.nvim_get_current_buf()
	local original_cwd = vim.loop.cwd()
	local test_buffer = nil
	local hook_ok, hook_err = xpcall(function()
		vim.cmd("cd " .. vim.fn.fnameescape(previous_path))
		test_buffer = vim.api.nvim_create_buf(true, false)
		vim.api.nvim_buf_set_name(test_buffer, source_file)
		vim.api.nvim_set_current_buf(test_buffer)
		vim.cmd("cd " .. vim.fn.fnameescape(next_path))
		worktree_hooks.emit(worktree_hooks.type.SWITCH, next_path, previous_path)
		assert(vim.api.nvim_buf_get_name(0) == target_file, "switch hook must follow the current file")
	end, debug.traceback)
	pcall(vim.cmd, "cd " .. vim.fn.fnameescape(original_cwd))
	if test_buffer and vim.api.nvim_buf_is_valid(test_buffer) then
		pcall(vim.api.nvim_set_current_buf, original_buffer)
		pcall(vim.api.nvim_buf_delete, test_buffer, { force = true })
	end
	vim.fn.delete(temp_root, "rf")
	assert(hook_ok, hook_err)

	-- Open the picker through its configured mapping with a stubbed, read-only
	-- worktree listing. Ctrl+F is explicitly disabled; normal Alt+D deletion and
	-- Alt+C creation remain available.
	local telescope_utils = require("telescope.utils")
	local original_worktree_listing = telescope_utils.get_os_command_output
	telescope_utils.get_os_command_output = function()
		return { "/tmp/worktree-smoke abc123 main" }, 0
	end
	local worktree_mapping = vim.fn.maparg("'pt", "n", false, true)
	assert(type(worktree_mapping.callback) == "function", "worktree picker mapping must use a Lua callback")
	local picker_ok, picker_err = pcall(worktree_mapping.callback)
	telescope_utils.get_os_command_output = original_worktree_listing
	assert(picker_ok, picker_err)
	local action_state = require("telescope.actions.state")
	local telescope_state = require("telescope.state")
	local prompt_bufnr
	assert(
		vim.wait(1000, function()
			prompt_bufnr = telescope_state.get_existing_prompt_bufnrs()[1]
			return prompt_bufnr ~= nil
		end),
		"worktree picker must open"
	)
	assert(action_state.get_current_picker(prompt_bufnr), "worktree picker state must be available")
	local function picker_mapping(mode, lhs)
		for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(prompt_bufnr, mode)) do
			if mapping.lhs:lower() == lhs:lower() then
				return mapping
			end
		end
	end
	for _, mode in ipairs({ "i", "n" }) do
		local force_mapping = picker_mapping(mode, "<C-f>")
		assert(force_mapping, "Ctrl+F must be mapped in " .. mode .. " mode")
		assert(
			(force_mapping.desc or ""):find("Force deletion disabled", 1, true),
			"Ctrl+F must use the explicit no-op mapping"
		)
		assert(type(force_mapping.callback) == "function", "Ctrl+F must use a Lua no-op callback")
		force_mapping.callback()
		assert(action_state.get_current_picker(prompt_bufnr), "Ctrl+F must leave the worktree picker open")
		for _, lhs in ipairs({ "<M-d>", "<M-c>" }) do
			local mapping = picker_mapping(mode, lhs)
			assert(mapping, "worktree picker must preserve " .. lhs .. " in " .. mode .. " mode")
			assert(
				(mapping.desc or ""):find("git_worktree.lua", 1, true),
				"worktree picker action must remain mapped: " .. lhs
			)
		end
	end
	require("telescope.actions").close(prompt_bufnr)

	vim.api.nvim_exec_autocmds("InsertEnter", {})
	assert(package.loaded["config.cmp"], "InsertEnter must configure completion")
	assert(package.loaded["config.snippets"], "completion must configure snippets")
	local sources = {}
	for _, source in pairs(require("cmp").get_registered_sources()) do
		sources[source.name] = true
	end
	for _, name in ipairs({ "buffer", "calc", "spell", "nvim_lua", "async_path", "luasnip" }) do
		assert(sources[name], "unregistered cmp source: " .. name)
	end

	require("conform")
	assert(lze.state("conform.nvim") == false, "require must trigger formatting setup")
	require("treesj")
	assert(package.loaded["config.treesj"], "require must configure Treesj")
	require("dap")
	assert(lze.state("nvim-dap") == false, "require must trigger DAP loading")
	assert(package.loaded["config.dap"], "require must configure debugging")
	for _, adapter in ipairs({ "pwa-node", "pwa-chrome", "coreclr", "php" }) do
		assert(require("dap").adapters[adapter], "missing debug adapter: " .. adapter)
	end
	for _, filetype in ipairs({ "typescript", "svelte", "cs", "php" }) do
		assert(#require("dap").configurations[filetype] > 0, "missing debug configurations: " .. filetype)
	end
	for _, executable in ipairs({ "js-debug", "netcoredbg", "php-debug" }) do
		assert(vim.fn.executable(executable) == 1, "missing debug executable: " .. executable)
	end
	assert(pcall(vim.treesitter.language.add, "lua"), "Nix must supply the Lua parser")
	assert(pcall(vim.treesitter.language.add, "svelte"), "Nix must supply the Svelte parser")
	local svelte =
		vim.treesitter.get_string_parser('<button {@attach tooltip(content)} class="test">Hover me</button>', "svelte")
	local svelte_root = svelte:parse()[1]:root()
	assert(not svelte_root:has_error(), "Svelte @attach syntax must parse without errors")
	assert(svelte_root:sexpr():find("(attach_tag", 1, true), "the patched Svelte parser must recognize @attach")
	vim.api.nvim_exec_autocmds("User", { pattern = "DeferredUIEnter", modeline = false })
	assert(
		vim.fn.maparg("<C-" .. vim.g.keymaps.k .. ">", "n"):find("TmuxNavigateUp", 1, true),
		"smooth scrolling must not overwrite pane-up navigation"
	)
	for _, key in ipairs({ "<C-u>", "<C-d>" }) do
		assert(vim.fn.maparg(key, "n", false, true).callback, "smooth scrolling must remain enabled for " .. key)
	end
	for _, name in ipairs({ "comment.nvim", "vim-pasta", "lualine.nvim", "harpoon2" }) do
		assert(lze.state(name) == false, "UI startup must load plugin: " .. name)
	end
	assert(package.loaded["config.lualine"], "UI startup must configure the statusline")
	assert(package.loaded.harpoon, "statusline must load its Harpoon dependency")
	assert(vim.fn.maparg("gcc", "n") ~= "", "deferred commenting must install mappings")
	-- Exercise the remaining setup hooks without invoking their commands. Exclude
	-- easy-dotnet because upstream setup can install/start its external backend.
	for name in pairs(seen) do
		if name ~= "easy-dotnet.nvim" and lze.state(name) then
			lze.trigger_load(name)
		end
	end
	assert(vim.fn.exists(":PhpActor") == 2, "PHP actions must expose the upstream command")
	vim.wait(100) -- Flush scheduled hook errors before exiting.
	assert(vim.v.errmsg == "", vim.v.errmsg)
end

local errors = {}
vim.notify = function(message, level)
	if level == vim.log.levels.ERROR then
		table.insert(errors, tostring(message))
	end
end

local ok, err = xpcall(test, debug.traceback)
if not ok or #errors > 0 then
	io.stderr:write((err or "") .. "\n" .. table.concat(errors, "\n") .. "\n")
	vim.cmd.cquit()
else
	print("lze smoke test passed")
	vim.cmd.qa({ bang = true })
end
