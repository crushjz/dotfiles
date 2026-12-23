local review = require 'opencode-review'

vim.keymap.set({ 'n', 'x' }, '<leader>cr', review.send_comment, { desc = 'OpenCode [R]eview comment & send' })
vim.keymap.set({ 'n', 'x' }, '<leader>cR', review.add_comment, { desc = 'OpenCode queue [R]eview comment' })
vim.keymap.set({ 'n', 'x' }, '<leader>cs', review.send, { desc = 'OpenCode [S]end review' })
vim.keymap.set('n', '<leader>cl', review.list, { desc = 'OpenCode [L]ist review comments' })
vim.keymap.set('n', '<leader>cf', review.preview, { desc = 'OpenCode [F]ull review preview' })
vim.keymap.set('n', '<leader>cS', review.select_session, { desc = 'OpenCode select [S]ession' })
vim.keymap.set('n', '<leader>cx', review.clear, { desc = 'OpenCode clear review' })

