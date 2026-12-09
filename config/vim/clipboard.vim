" Over SSH, the + register would be the remote machine's clipboard. Send yanks
" through the terminal (OSC 52) instead, so they land on the Mac in front of
" you. On macOS, Vim only uses osc52 when it's the sole clipmethod.
if !empty($SSH_CONNECTION)
  " Auto-detection queries the terminal, which a multiplexer may not pass on
  let g:osc52_force_avail = 1
  " Ghostty's ⌘V already pastes, and an unanswered paste query blocks Vim
  let g:osc52_disable_paste = 1
  packadd osc52
  set clipmethod=osc52
endif

" ,y copies to the system clipboard: ,yy a line, ,yiw a word, or ,y on a
" visual selection (which a mouse drag makes). ⌘V pastes, via the terminal.
nnoremap <leader>y "+y
xnoremap <leader>y "+y
