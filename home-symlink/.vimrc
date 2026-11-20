" NOTE -- THERE IS NOT NO COPYING WITH "d",
" USE "m" FOR THAT (thanks, EasyClip!)

" syntax and color scheme
syntax enable
let base16colorspace=256  " Access colors present in 256 colorspace

" In normal mode, press Tab or Shift-Tab to adjust the indent on the current
" line and position the cursor on the first nonblank character; in insert
" mode, press Shift-Tab to unindent; in visual mode, press Tab or Shift-Tab to
" adjust the indent on selected lines.
" from https://vim.fandom.com/wiki/Shifting_blocks_visually
nnoremap <Tab> >>_
nnoremap <S-Tab> <<_
inoremap <S-Tab> <C-D>
vnoremap <Tab> >gv
vnoremap <S-Tab> <gv

" store swap files in a centralized location instead
" that all over the files system
set directory^=$HOME/.vim/tmp/

" ignore compatibility with vi
set nocompatible

if has('win32') || has('win64')
    set runtimepath=$HOME/.vim,$VIM/vimfiles,$VIMRUNTIME,$VIM/vimfiles/after,$HOME/.vim/after
endif

" autoindent
filetype off                  " required
filetype plugin indent on

" Toggle paste mode to prevent auto-indent/mangle when pasting from clipboard.
" Ctrl+P toggles in normal mode; F2 keeps working in all modes (including
" insert) via pastetoggle so insert-mode Ctrl+P completion is preserved.
nnoremap <C-p> :set invpaste paste?<CR>
nnoremap <F2> :set invpaste paste?<CR>
set pastetoggle=<F2>
set showmode

" Show line numbers (is it even a text editor w/o them?!
set number

" disable the fucking bell
set t_vb=
set visualbell

" remove all trailing spaces on save
autocmd BufWritePre * :%s/\(\s\|\r\)\+$//e

" enable forward delete in os x
inoremap <C-d> <Del>

" Map Ctrl-A -> Start of line, Ctrl-E -> End of line
" (damn macOS trained my muscle memory to expect emacs
" shortcuts for begin/end line everywhere!)
map <C-a> <Home>
map <C-e> <End>
imap <C-a> <Home>
imap <C-e> <End>
inoremap <C-a> <Home>
inoremap <C-e> <End>

" Keep Option+word motions in insert mode for terminals that send
" them as Meta-b / Meta-f or Meta-arrow escape sequences.
inoremap <M-b> <C-o>b
inoremap <M-f> <C-o>e
inoremap <M-Left> <C-o>b
inoremap <M-Right> <C-o>e
inoremap <M-Up> <C-o>{
inoremap <M-Down> <C-o>}

"rremap ':' to ';'
nmap ; :

"enable mouse
set mouse=a

"move forward with f
map     f   e

" " Leaving this here for reference
" if v:version >= 704 && has("unix")
"     let s:uname = system("uname")
"     let s:uname_full = system("cat /etc/*-release")
"     if s:uname == "Darwin\n"
"         set clipboard=unnamed
"     elseif s:uname_full =~ "Amazon Linux"
"         " dev-desktop doesn't like unnamed clipboard
"         set clipboard=
"     else
"         set clipboard=unnamedplus
"     endif
" else
"     set clipboard=unnamed
" endif

" remap ctrl + w by itself to nothing
inoremap <C-w> <Nop>

" Quickly edit/reload the vimrc file
nmap <silent> <leader-e> :e $MYVIMRC<CR>
nmap <silent> <leader-r> :so $MYVIMRC<CR>

" Reverse colors on selection
hi Visual term=reverse cterm=reverse guibg=Grey

" allow backspacing over everything in insert mode
set backspace=indent,eol,start

" Show a vertical guide at column 80 to keep lines within a readable length.
" Compute ColorColumn from Normal background: 20% lighter on dark themes
" (fg lighter than bg) or 20% darker on light themes. Falls back to
" &background when Normal has no explicit hex background (e.g. terminal default).
set colorcolumn=80
function! s:SetSubtleColorColumn(...) abort
    let l:trust_background = a:0 > 0 ? a:1 : 0
    let l:bg = synIDattr(synIDtrans(hlID('Normal')), 'bg#', 'gui')
    let l:fg = synIDattr(synIDtrans(hlID('Normal')), 'fg#', 'gui')

    if l:bg =~# '^#\x\{6}$'
        let l:r = str2nr(l:bg[1:2], 16)
        let l:g = str2nr(l:bg[3:4], 16)
        let l:b = str2nr(l:bg[5:6], 16)
        let l:bg_lum = 0.299 * l:r + 0.587 * l:g + 0.114 * l:b

        if l:fg =~# '^#\x\{6}$'
            let l:fg_lum = 0.299 * str2nr(l:fg[1:2], 16)
                        \ + 0.587 * str2nr(l:fg[3:4], 16)
                        \ + 0.114 * str2nr(l:fg[5:6], 16)
            let l:dark_theme = l:fg_lum > l:bg_lum
        else
            let l:dark_theme = l:bg_lum < 128.0
        endif

        if l:dark_theme
            " Dark theme: blend 20% toward white.
            let l:r = float2nr(round(l:r + (255 - l:r) * 0.2))
            let l:g = float2nr(round(l:g + (255 - l:g) * 0.2))
            let l:b = float2nr(round(l:b + (255 - l:b) * 0.2))
            let l:ctermbg = '237'
        else
            " Light theme: blend 20% toward black.
            let l:r = float2nr(round(l:r * 0.8))
            let l:g = float2nr(round(l:g * 0.8))
            let l:b = float2nr(round(l:b * 0.8))
            let l:ctermbg = '253'
        endif

        let l:gui = printf('#%02x%02x%02x', l:r, l:g, l:b)
        execute 'highlight ColorColumn ctermbg=' . l:ctermbg . ' guibg=' . l:gui
    else
        " No explicit Normal guibg (terminal default). &background is often
        " misdetected as light, so require corroborating evidence before using
        " a light column unless &background was explicitly set (OptionSet).
        let l:is_dark = &background ==# 'dark'
        if !l:is_dark && !l:trust_background
            let l:cfgbg = $COLORFGBG
            let l:ctermbg_norm = synIDattr(synIDtrans(hlID('Normal')), 'bg')
            let l:ctermfg_norm = synIDattr(synIDtrans(hlID('Normal')), 'fg')
            if l:cfgbg =~# ';'
                let l:parts = split(l:cfgbg, ';')
                let l:bg_idx = str2nr(l:parts[len(l:parts) - 1])
                let l:is_dark = l:bg_idx <= 6 || l:bg_idx == 8
            elseif l:ctermbg_norm !=# '' && l:ctermbg_norm !=# '-1'
                " ctermbg is set explicitly; trust &background=light.
                let l:is_dark = 0
            elseif l:ctermfg_norm =~# '^\d\+$' && str2nr(l:ctermfg_norm) <= 6
                " Dark cterm foreground suggests a light background.
                let l:is_dark = 0
            elseif has('macunix') && trim(system('defaults read -g AppleInterfaceStyle 2>/dev/null')) !=# 'Dark'
                " macOS is in light appearance mode; trust &background=light.
                let l:is_dark = 0
            else
                let l:is_dark = 1
            endif
        endif
        if l:is_dark
            highlight ColorColumn ctermbg=237 guibg=#3a3a3a
        else
            highlight ColorColumn ctermbg=253 guibg=#dadada
        endif
    endif
endfunction

" Recompute on startup, colorscheme changes, or background toggles.
" Defer via timer so Normal is fully set after ColorScheme/background changes.
augroup SubtleColorColumn
    autocmd!
    autocmd ColorScheme * call timer_start(0, {-> s:SetSubtleColorColumn()})
    autocmd VimEnter * call timer_start(0, {-> s:SetSubtleColorColumn()})
    autocmd OptionSet background call timer_start(0, {-> s:SetSubtleColorColumn(1)})
augroup END
call s:SetSubtleColorColumn()

" Markdown: underscores inside words (e.g. snake_case) are matched as
" markdownError by Vim's syntax (red background, white foreground).
" Keep a neutral background with muted red text so it is less distracting.
autocmd FileType markdown,mkd highlight markdownError ctermbg=NONE ctermfg=167 guibg=NONE guifg=#d75f5f

" save by ctrl+s
noremap <silent> <C-s>          :update<CR>
vnoremap <silent> <C-s>         <C-C>:update<CR>
inoremap <silent> <C-s>         <C-O>:update<CR>

" set Ctrl + q to close vim
noremap <silent> <C-q>          :q<CR>
vnoremap <silent> <C-q>         <C-C>:q<CR>
inoremap <silent> <C-q>         <C-O>:q<CR>

" set leader key shortcuts
let mapleader = "`"

" use soft tabs of size 4
set tabstop=4
set shiftwidth=4
set softtabstop=4
set expandtab

set autoindent    " always set autoindenting on
set copyindent    " copy the previous indentation on autoindenting

set shiftround    " use multiple of shiftwidth when indenting with '<' and '>'
set showmatch     " set show matching parenthesis
set ignorecase    " ignore case when searching
set smartcase     " ignore case if search pattern is all lowercase,
                    "    case-sensitive otherwise
set smarttab      " insert tabs on the start of a line according to
                    "    shiftwidth, not tabstop

set history=1000         " remember more commands and search history
set undolevels=1000      " use many muchos levels of undo
set wildignore=*.swp,*.bak,*.pyc,*.class


" new horizontal split should open below, new vertical
" split should open to the right
set splitright
set splitbelow

" use U for redo
nmap U <c-r>

" removes scrollbar in Gui VIM
set guioptions-=r

" activate incremental search"
set incsearch

" sudo write
ca w!! w !sudo tee >/dev/null "%"

" open a file with ctrl+o, open in new tab with ctrl+o ctrl+o
nnoremap <C-o>      :edit<Space>
nnoremap <C-o><C-o> :tabe<Space>

" unbind C-T so that it can be reused later
nnoremap <C-T>  <NOP>
inoremap <C-T>  <NOP>
vnoremap <C-T>  <NOP>

" easier tab navigation
nnoremap <C-T><Left>      :tabprevious<CR>
nnoremap <C-T><Right>     :tabnext<CR>
inoremap <C-T><Left>      <C-C>:tabprevious<CR>
inoremap <C-T><Right>     <C-C>:tabnext<CR>
vnoremap <C-T><Left>      <C-C>:tabprevious<CR>
vnoremap <C-T><Right>     <C-C>:tabnext<CR>

" easier splits navigation
nnoremap <C-W><Down>      <C-W><C-J>
nnoremap <C-W><Up>        <C-W><C-K>
nnoremap <C-W><Left>      <C-W><C-L>
nnoremap <C-W><Right>     <C-W><C-H>

" open a new horizontal split with ", vertical with %
" this is like tmux!
nnoremap <C-w>"     <C-W>n
nnoremap <C-w>%     :vnew<CR>

" Toggle explorer with ctrl x
let g:NetrwIsOpen=0
function! ToggleNetrw()
    if g:NetrwIsOpen
        let i = bufnr("$")
        while (i >= 1)
            if (getbufvar(i, "&filetype") == "netrw")
                silent exe "bwipeout " . i
            endif
            let i-=1
        endwhile
        let g:NetrwIsOpen=0
    else
        let g:NetrwIsOpen=1
        silent Explore
    endif
endfunction
noremap <silent> <C-x> :call ToggleNetrw()<CR>
