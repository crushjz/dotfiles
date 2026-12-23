local wk = require 'which-key'

wk.setup {}

wk.add {
  { '<leader>s', group = '[S]earch' },
  { '<leader>h', group = 'Session [H]istory' },
  { '<leader>g', group = 'Git' },
  { '<leader>c', group = 'AI tools' },
  { '<leader>t', group = '[T]oggle' },
}
