require('treesitter-context').setup {
  -- Don't show the context window automatically; enable it on demand.
  enable = false,
}

-- Toggle the treesitter context window when needed.
vim.keymap.set('n', '<leader>tc', '<cmd>TSContext toggle<cr>', { desc = 'Toggle treesitter [C]ontext' })
