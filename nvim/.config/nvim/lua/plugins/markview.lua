require('markview').setup {
  -- Don't render previews automatically when opening a file.
  preview = {
    enable = false,
    icon_provider = 'devicons', -- using nvim-web-devicons already in your setup
  },
}

-- Toggle markview previews globally when needed.
vim.keymap.set('n', '<leader>tm', '<cmd>Markview<cr>', { desc = 'Toggle [M]arkview previews' })
