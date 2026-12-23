-- Headless self-check: nvim --headless -u NONE -l nvim/.config/nvim/tests/opencode-review.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd() .. '/nvim/.config/nvim')

local review = require 'opencode-review'

-- 1. Pure prompt formatting (single comment vs multi-comment)
local single_text, single_files = review.format_prompt {
  { filepath = '/repo/src/a.lua', relpath = 'src/a.lua', l1 = 61, l2 = 65, comment = 'Fix range' },
}
assert(single_text == 'L61-65: Fix range', 'unexpected single-comment text: ' .. single_text)
assert(#single_files == 1 and single_files[1].uri == 'file:///repo/src/a.lua?start=61&end=65', 'unexpected single-comment attachment')
assert(single_files[1].name == 'src/a.lua', 'unexpected single-comment attachment name')

local multi_text, multi_files = review.format_prompt {
  { filepath = '/repo/src/a.lua', relpath = 'src/a.lua', l1 = 10, l2 = 10, comment = 'Rename x' },
  { filepath = '/repo/README.md', relpath = 'README.md', l1 = 2, l2 = 4, comment = 'Fix docs' },
}
assert(multi_text:find '^Review comments on local changes:', 'missing multi-comment header')
assert(multi_text:find '1%. `src/a.lua:10`\nComment: Rename x', 'missing first multi-comment entry')
assert(multi_text:find '2%. `README.md:2%-4`\nComment: Fix docs', 'missing second multi-comment entry')
assert(#multi_files == 2 and multi_files[2].uri == 'file:///repo/README.md?start=2&end=4', 'unexpected multi-comment attachments')

-- 2. Queue + extmark + async send + failure preservation
local orig_system, orig_input, orig_select, orig_notify = vim.system, vim.ui.input, vim.ui.select, vim.notify
local calls = {}
local fail_next_post = true

vim.notify = function() end
vim.ui.input = function(_, cb)
  cb 'Handle nil case'
end
vim.ui.select = function(items, _, cb)
  cb(items[1])
end
vim.system = function(cmd, _, cb)
  table.insert(calls, cmd)
  if cmd[2] == 'session' then
    cb { code = 0, stdout = vim.json.encode { { id = 'ses_test123', title = 'Test' } }, stderr = '' }
  elseif cmd[2] == 'api' then
    if fail_next_post then
      fail_next_post = false
      cb { code = 1, stdout = '', stderr = 'HTTP 500' }
    else
      cb { code = 0, stdout = '{}', stderr = '' }
    end
  end
end

local bufnr = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(bufnr, vim.fn.getcwd() .. '/nvim/.config/nvim/init.lua')
vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'local a = 1', 'local b = 2' })
vim.api.nvim_set_current_buf(bufnr)
vim.api.nvim_win_set_cursor(0, { 2, 0 })

local ns = vim.api.nvim_create_namespace 'opencode-review'
review.add_comment()
vim.wait(50)
assert(#vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {}) == 1, 'expected extmark after queueing comment')

-- List populates quickfix with the queued comment
review.list()
local qf = vim.fn.getqflist { title = 1, items = 1 }
assert(qf.title == 'OpenCode Review Comments', 'unexpected quickfix title')
assert(#qf.items == 1 and qf.items[1].lnum == 2 and qf.items[1].text == 'Handle nil case', 'unexpected quickfix item')
vim.cmd.cclose()

-- Preview opens floating markdown window with session info and q / <Esc> / s keymaps
review.preview()
local float_win = vim.api.nvim_get_current_win()
local float_buf = vim.api.nvim_get_current_buf()
assert(vim.api.nvim_win_get_config(float_win).relative == 'editor', 'expected floating window')
assert(vim.bo[float_buf].filetype == 'markdown', 'expected markdown filetype')
local float_text = table.concat(vim.api.nvim_buf_get_lines(float_buf, 0, -1, false), '\n')
assert(float_text:find 'not selected', 'expected unselected session note before picking')
assert(float_text:find 'L2: Handle nil case', 'expected comment in float preview')
vim.api.nvim_feedkeys('q', 'x', false)
assert(not vim.api.nvim_win_is_valid(float_win), 'expected q to close float')

-- First send fails: queue, extmark, and cached session title remain intact
review.send()
vim.wait(50)
assert(#vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {}) == 1, 'extmark should remain after failed send')

-- Second send triggered via `s` inside preview float: shows selected session name, closes float, clears extmark, posts prompt
review.preview()
local float_win2 = vim.api.nvim_get_current_win()
local float_text2 = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_get_current_buf(), 0, -1, false), '\n')
assert(float_text2:find 'Session: %*%*Test%*%* %(`ses_test123`%)', 'expected selected session name in preview')
vim.api.nvim_feedkeys('s', 'x', false)
assert(not vim.api.nvim_win_is_valid(float_win2), 'expected s to close float')
vim.wait(50)
assert(#vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {}) == 0, 'extmark should clear after successful send')
assert(#calls == 3, 'expected session list + 2 prompt posts, got ' .. #calls)
assert(calls[3][4] == '/api/session/ses_test123/prompt', 'unexpected API path')
local payload = vim.json.decode(calls[3][6])
assert(payload.text == 'L2: Handle nil case', 'unexpected payload text: ' .. payload.text)
assert(type(payload.files) == 'table' and #payload.files == 1, 'expected 1 file attachment')
local att = payload.files[1]
assert(att.uri:find '%?start=2&end=2$', 'expected line range query on file URI')
assert(att.name == 'nvim/.config/nvim/init.lua', 'unexpected attachment name')
assert(att.mention == nil, 'did not expect mention when filename is omitted')

-- 3. send_comment prompts for session if unset and sends only the new comment while keeping any queued comments
package.loaded['opencode-review'] = nil
review = require 'opencode-review'
calls = {}

vim.api.nvim_win_set_cursor(0, { 1, 0 })
review.add_comment()
vim.wait(50)
assert(#vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {}) == 1, 'expected queued extmark before send_comment')

vim.api.nvim_win_set_cursor(0, { 2, 0 })
vim.ui.input = function(_, cb)
  cb 'Send immediately'
end
review.send_comment()
vim.wait(50)
assert(#vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {}) == 1, 'queued extmark should remain after send_comment')
assert(#calls == 2, 'expected session list + prompt post for send_comment, got ' .. #calls)
assert(calls[1][2] == 'session', 'expected session selection when no session is set')
assert(calls[2][4] == '/api/session/ses_test123/prompt', 'unexpected API path for send_comment')
local immediate_payload = vim.json.decode(calls[2][6])
assert(immediate_payload.text == 'L2: Send immediately', 'unexpected immediate payload text: ' .. immediate_payload.text)
assert(#immediate_payload.files == 1 and immediate_payload.files[1].uri:find '%?start=2&end=2$', 'expected attachment on send_comment')

vim.system, vim.ui.input, vim.ui.select, vim.notify = orig_system, orig_input, orig_select, orig_notify
print 'opencode-review tests passed'
