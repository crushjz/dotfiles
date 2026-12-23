local M = {}

local ns = vim.api.nvim_create_namespace 'opencode-review'
local queues = {}
local sessions_by_root = {}

local function project_root(bufnr)
  return vim.fs.root(bufnr, '.git') or vim.fn.getcwd()
end

local function clear_marks(items)
  for _, item in ipairs(items) do
    if item.mark_id and vim.api.nvim_buf_is_valid(item.bufnr) then
      pcall(vim.api.nvim_buf_del_extmark, item.bufnr, ns, item.mark_id)
    end
  end
end

local function capture_target()
  local bufnr = vim.api.nvim_get_current_buf()
  local filepath = vim.api.nvim_buf_get_name(bufnr)
  if filepath == '' then
    vim.notify('OpenCode review: buffer has no file path', vim.log.levels.WARN)
    return nil
  end

  local mode = vim.fn.mode()
  local l1, l2
  if mode:match '^[vV\22]' then
    l1 = vim.fn.line 'v'
    l2 = vim.fn.line '.'
    if l1 > l2 then
      l1, l2 = l2, l1
    end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<Esc>', true, false, true), 'nx', false)
  else
    l1 = vim.fn.line '.'
    l2 = l1
  end

  local root = project_root(bufnr)
  local relpath = vim.fs.relpath(root, filepath) or filepath

  return {
    bufnr = bufnr,
    filepath = filepath,
    root = root,
    relpath = relpath,
    l1 = l1,
    l2 = l2,
  }
end

local function file_attachment(item)
  if not item.filepath or item.filepath == '' then
    return nil
  end
  return {
    uri = vim.uri_from_fname(item.filepath) .. ('?start=%d&end=%d'):format(item.l1, item.l2),
    name = item.relpath,
  }
end

local function line_range(item)
  return item.l1 == item.l2 and tostring(item.l1) or ('%d-%d'):format(item.l1, item.l2)
end

function M.format_prompt(comments)
  if #comments == 1 then
    local item = comments[1]
    local files = {}
    local att = file_attachment(item)
    if att then
      table.insert(files, att)
    end
    return ('L%s: %s'):format(line_range(item), item.comment), files
  end

  local out = { 'Review comments on local changes:' }
  local files = {}
  for i, item in ipairs(comments) do
    table.insert(out, '')
    table.insert(out, ('%d. `%s:%s`'):format(i, item.relpath, line_range(item)))
    table.insert(out, 'Comment: ' .. item.comment)
    local att = file_attachment(item)
    if att then
      table.insert(files, att)
    end
  end
  return table.concat(out, '\n'), files
end

local function session_title(s)
  return (s.title and s.title ~= '') and s.title or '(untitled)'
end

local function pick_session(root, cb)
  vim.system({ 'opencode', 'session', 'list', '--format', 'json', '-n', '20' }, { cwd = root, text = true }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        local msg = (res.stderr ~= '' and res.stderr or res.stdout or 'failed to list sessions'):gsub('%s+$', '')
        vim.notify('OpenCode review: ' .. msg, vim.log.levels.ERROR)
        return
      end

      local ok, sessions = pcall(vim.json.decode, res.stdout)
      if not ok or type(sessions) ~= 'table' or #sessions == 0 then
        vim.notify('OpenCode review: no sessions found for ' .. root, vim.log.levels.WARN)
        return
      end

      vim.ui.select(sessions, {
        prompt = 'Send review to OpenCode session:',
        format_item = function(s)
          return ('%s  [%s]'):format(session_title(s), s.id)
        end,
      }, function(choice)
        if not choice then
          return
        end
        local session = { id = choice.id, title = session_title(choice) }
        sessions_by_root[root] = session
        cb(session)
      end)
    end)
  end)
end

local function finish_send(root, session, items, clear_queue, ok, err)
  if not ok then
    if err:find 'SessionNotFoundError' then
      sessions_by_root[root] = nil
    end
    vim.notify('OpenCode review send failed: ' .. err, vim.log.levels.ERROR)
    return
  end

  if clear_queue then
    clear_marks(items)
    queues[root] = nil
  end
  local count = #items
  vim.notify(('Sent %d review comment%s to %s (%s)'):format(count, count == 1 and '' or 's', session.title, session.id), vim.log.levels.INFO)
end

local function send_via_api(root, session, items, clear_queue)
  local text, files = M.format_prompt(items)
  local body = { text = text }
  if #files > 0 then
    body.files = files
  end
  local payload = vim.json.encode(body)

  vim.system({ 'opencode', 'api', 'post', '/api/session/' .. session.id .. '/prompt', '--data', payload }, { cwd = root, text = true }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        local err = (res.stderr ~= '' and res.stderr or res.stdout or 'request failed'):gsub('%s+$', '')
        finish_send(root, session, items, clear_queue, false, err)
        return
      end
      finish_send(root, session, items, clear_queue, true)
    end)
  end)
end

local function send_with_session(root, items, clear_queue)
  local session = sessions_by_root[root]
  if session then
    send_via_api(root, session, items, clear_queue)
  else
    pick_session(root, function(chosen)
      send_via_api(root, chosen, items, clear_queue)
    end)
  end
end

function M.add_comment()
  local target = capture_target()
  if not target then
    return
  end

  vim.ui.input({ prompt = 'Review comment: ' }, function(input)
    if not input or not input:match '%S' then
      return
    end
    local comment = vim.trim(input)
    local mark_id = vim.api.nvim_buf_set_extmark(target.bufnr, ns, target.l1 - 1, 0, {
      virt_text = { { ' 💬 ' .. comment, 'Comment' } },
      virt_text_pos = 'eol',
    })

    target.comment = comment
    target.mark_id = mark_id

    queues[target.root] = queues[target.root] or {}
    table.insert(queues[target.root], target)
    vim.notify(('Queued review comment (%d pending)'):format(#queues[target.root]), vim.log.levels.INFO)
  end)
end

function M.send_comment()
  local target = capture_target()
  if not target then
    return
  end

  vim.ui.input({ prompt = 'Review comment (send now): ' }, function(input)
    if not input or not input:match '%S' then
      return
    end
    target.comment = vim.trim(input)
    send_with_session(target.root, { target }, false)
  end)
end

function M.send()
  local root = project_root(0)
  local queue = queues[root]
  if queue and #queue > 0 then
    send_with_session(root, vim.list_extend({}, queue), true)
    return
  end

  M.send_comment()
end

function M.select_session()
  local root = project_root(0)
  pick_session(root, function(session)
    vim.notify(('OpenCode review session: %s (%s)'):format(session.title, session.id), vim.log.levels.INFO)
  end)
end

function M.list()
  local root = project_root(0)
  local queue = queues[root]
  if not queue or #queue == 0 then
    vim.notify('No pending OpenCode review comments', vim.log.levels.INFO)
    return
  end

  local qf = {}
  for _, item in ipairs(queue) do
    local range = item.l1 == item.l2 and '' or ('[L%d-%d] '):format(item.l1, item.l2)
    table.insert(qf, {
      bufnr = vim.api.nvim_buf_is_valid(item.bufnr) and item.bufnr or nil,
      filename = item.filepath,
      lnum = item.l1,
      end_lnum = item.l2,
      text = range .. item.comment,
    })
  end

  vim.fn.setqflist({}, ' ', { title = 'OpenCode Review Comments', items = qf })
  vim.cmd.copen()
end

function M.preview()
  local root = project_root(0)
  local queue = queues[root]
  if not queue or #queue == 0 then
    vim.notify('No pending OpenCode review comments', vim.log.levels.INFO)
    return
  end

  local session = sessions_by_root[root]
  local header = session and ('Session: **%s** (`%s`)'):format(session.title, session.id) or 'Session: *(not selected — will prompt on send)*'
  local lines = { header, '---', '' }
  local prompt_text = M.format_prompt(queue)
  vim.list_extend(lines, vim.split(prompt_text, '\n', { plain = true }))
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = 'markdown'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].modifiable = false

  local width = math.max(20, math.min(100, math.floor(vim.o.columns * 0.8)))
  local height = math.max(5, math.min(#lines + 2, math.floor(vim.o.lines * 0.8)))
  local win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    style = 'minimal',
    border = 'rounded',
    title = ' OpenCode Review (s: send, q: close) ',
    title_pos = 'center',
  })
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true

  local function close()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end

  vim.keymap.set('n', 'q', close, { buffer = buf, nowait = true })
  vim.keymap.set('n', '<Esc>', close, { buffer = buf, nowait = true })
  vim.keymap.set('n', 's', function()
    close()
    send_with_session(root, vim.list_extend({}, queue), true)
  end, { buffer = buf, nowait = true })
end

function M.clear()
  local root = project_root(0)
  local queue = queues[root]
  if not queue or #queue == 0 then
    vim.notify('No pending OpenCode review comments', vim.log.levels.INFO)
    return
  end
  clear_marks(queue)
  queues[root] = nil
  vim.notify('Cleared pending OpenCode review comments', vim.log.levels.INFO)
end

return M
