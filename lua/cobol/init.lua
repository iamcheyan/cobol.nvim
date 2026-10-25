-- lua/cobol/init.lua
-- cobol.nvim: Modern COBOL development & visual enhancement toolkit for Neovim

local M = {}

local default_config = {
  enabled = true,
  columns = { 7, 8, 12, 73 },  -- 标尺列：7 (Ind), 8 (Area A), 12 (Area B), 73 (Past Area B)
  show_lines = true,           -- 使用纯字符细线标尺 (│)，零背景色
  char = "│",                  -- 细线字符 (U+2502)
  show_winbar = true,          -- 顶部面包屑与结构提示
  caps_mode = false,            -- 是否开启 ISPF Smart CAPS 模式
  show_breadcrumbs = true,     -- 顶部 Winbar 实时显示 Division > Section > Paragraph 面包屑
  show_waiting_closures = true,-- Winbar 右端显示待闭合栈 (END-IF · END-EVALUATE …)
  structure_scope = {
    enable = true,              -- 启用闭合结构范围高亮与垂直连接虚线（聚焦当前单组结构）
    char = "┆",                 -- 闭合连接虚线字符 (可选 "┆", "┊", "╎", "│")
    show_branches = true,       -- 高亮 ELSE 与 WHEN 等分支关键字
  },
  show_hierarchy_hint = true,  -- DATA DIVISION 行尾显示父级结构回溯 (← 05 PARENT)
  show_pic_size = true,        -- DATA DIVISION 实时显示字段字节数与 01 Record 内存总计
  highlight_levels = true,     -- 突出高亮 88 级条件名与 01 级记录
  show_colorcolumn = false,    -- 禁用粗背景色块
  highlight_overflow = true,   -- 72 列越界代码告警
  overflow_col = 72,
  disable_indent_guide = true, -- 自动禁用当前 COBOL buffer 的通用缩进线（如 ibl）
  smart_tab = true,            -- 智能对齐 Tab
  smart_comments = true,       -- 第 7 列智能注释切换
  keymaps = true,              -- 默认快捷键
  project_root = nil,          -- 项目根目录；未设置时使用当前文件目录
  source_format = "auto",     -- auto、fixed 或 free
  copybook_paths = { ".", "./cpy", "./copy", "./copybooks", "./include", "../copybooks", "../include" },
  cobc_command = "cobc",      -- GnuCOBOL 编译器命令
  cobc_extra_args = {},        -- 传给 cobc 的额外参数
  folding = {
    enable = true,              -- 使用 COBOL Division/Section/Paragraph 结构折叠
    -- "auto" leaves 'foldtext' to nvim-ufo when it manages the buffer (ufo
    -- already renders the structure keyword plus a line count), "plugin" forces
    -- this plugin's "+-- IF STATUS = \"A\"" summary, "off" never touches it.
    foldtext = "auto",
  },
  diagnostics = {
    enable = true,              -- 启用 GnuCOBOL 异步语法飞检与诊断
    on_save = true,             -- 保存时立即飞检 (BufWritePost)
    on_change = true,           -- 内容变更时防抖飞检 (TextChanged)
    debounce_ms = 600,          -- 防抖延时毫秒
    warnings = { "all", "no-obsolete" }, -- 编译器警告控制
    dialect = nil,              -- COBOL 方言 (默认 nil 使用 GnuCOBOL 原生)
    copybook_paths = nil,      -- 兼容旧配置；默认继承顶层 copybook_paths
  },
  completion = {
    enable = true,              -- 如果安装 blink.cmp，自动注册 COBOL source
  },
}

M.config = vim.deepcopy(default_config)
M.state = {
  enabled = true,
}

M.ns_ruler = vim.api.nvim_create_namespace("cobol_nvim_ruler")
M.ns_hint = vim.api.nvim_create_namespace("cobol_nvim_hint")

function M.register_completion()
  if not M.config.completion or not M.config.completion.enable then return false end

  local ok, blink = pcall(require, "blink.cmp")
  if not ok or type(blink.add_source_provider) ~= "function" then return false end

  pcall(blink.add_source_provider, "cobol", {
    name = "COBOL",
    module = "cobol.completion.blink",
    score_offset = 10,
  })

  if type(blink.add_filetype_source) == "function" then
    for _, filetype in ipairs({ "cobol", "cbl", "cob" }) do
      pcall(blink.add_filetype_source, filetype, "cobol")
    end
  end
  return true
end

function M.get_project_root(bufnr, current_file)
  local configured = M.config.project_root
  if type(configured) == "function" then
    configured = configured(bufnr or vim.api.nvim_get_current_buf())
  end
  if type(configured) == "string" and configured ~= "" then
    configured = vim.fn.expand(configured)
    if not vim.startswith(configured, "/") then
      configured = vim.fn.getcwd() .. "/" .. configured
    end
    configured = vim.fs.normalize(configured)
    if vim.fn.isdirectory(configured) == 1 then
      return configured
    end
  end

  current_file = current_file or vim.api.nvim_buf_get_name(bufnr or vim.api.nvim_get_current_buf())
  if current_file and current_file ~= "" then
    local file_dir = vim.fs.dirname(vim.fs.normalize(current_file))
    if file_dir and vim.fn.isdirectory(file_dir) == 1 then
      return file_dir
    end
  end

  local cwd = vim.fs.normalize(vim.fn.getcwd())
  if vim.fn.isdirectory(cwd) == 1 then
    return cwd
  end
  return nil
end

function M.get_copybook_paths()
  local paths = M.config.copybook_paths
  if M.config.diagnostics and M.config.diagnostics.copybook_paths then
    paths = M.config.diagnostics.copybook_paths
  end
  return paths or { "." }
end

function M.detect_format(bufnr)
  local configured = M.config.source_format
  if configured == "fixed" or configured == "free" then
    return configured
  end
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, math.min(80, vim.api.nvim_buf_line_count(bufnr)), false)
  for _, line in ipairs(lines) do
    if line:match("^%d%d%d%d%d%d[%s*/]") or (#line >= 7 and (line:sub(7, 7) == "*" or line:sub(7, 7) == "/")) then
      return "fixed"
    end
    -- A full-line *> marker is the free-format equivalent of a fixed-format
    -- column-7 comment. Recognize it so uncommenting a free-format buffer does
    -- not fall back to the fixed-format default.
    if line:match("^%s*%*>" ) then
      return "free"
    end
    if line:match("^%s*[%w%-]+%s+DIVISION%s*%.") and not line:match("^%s%s%s%s%s%s%s") then
      return "free"
    end
  end
  return "fixed"
end

-- 初始化高亮组（融入 Fresh / Catppuccin / High Contrast 配色）
function M.setup_highlights()
  local set = function(group, opts)
    opts.default = true
    vim.api.nvim_set_hl(0, group, opts)
  end

  set("cobolNvimComment", { link = "Comment" })

  local function hl(name)
    return vim.api.nvim_get_hl(0, { name = name, link = false })
  end
  local normal = hl("Normal")
  local statusline = hl("StatusLine")
  local cursorline = hl("CursorLine")
  -- Copy only the foreground from a semantic group. These labels sit on the
  -- statusline, WinBar, or CursorLine surface, so the source group's own
  -- background must not leak through.
  local function themed(group, source, opts)
    local src = hl(source)
    opts = opts or {}
    opts.fg = src.fg or normal.fg
    opts.ctermfg = src.ctermfg or normal.ctermfg
    vim.api.nvim_set_hl(0, group, opts)
  end
  local function status(group, opts)
    opts = opts or {}
    opts.fg = statusline.fg or normal.fg
    opts.ctermfg = statusline.ctermfg or normal.ctermfg
    vim.api.nvim_set_hl(0, group, opts)
  end

  -- Ruler lines: keep them subtle, but derive both colors from the theme.
  themed("CobolRulerLine", "Comment", { bg = "NONE" })
  themed("CobolRulerLineInd", "NonText", { bg = "NONE" })

  -- The ruler occupies the theme-provided WinBar surface. Do not paint
  -- per-column backgrounds: those hard-coded blocks looked like corruption
  -- whenever the active colorscheme used a different bar palette.
  for _, group in ipairs({
    "CobolRulerBase", "CobolRulerSeq", "CobolRulerInd", "CobolRulerAreaA",
    "CobolRulerAreaB", "CobolRulerIdent", "CobolBreadcrumbProc",
    "CobolBreadcrumbData", "CobolBreadcrumbEnv", "CobolBreadcrumbId",
  }) do
    set(group, { link = "WinBar" })
  end

  -- Statusline labels use the StatusLine foreground, which is guaranteed to
  -- contrast with the active statusline background.
  status("CobolStatusFormat", { bold = true })
  status("CobolStatusArea", { bold = true })
  status("CobolStatusField", {})
  status("CobolStatusPic", { italic = true })
  status("CobolStatusSize", { bold = true })
  status("CobolStatusRecord", { bold = true })

  -- Inline DATA DIVISION / hint labels follow the active syntax palette.
  themed("CobolLevel88", "Constant", { bold = true })
  themed("CobolConditionName", "Type", { bold = true })
  themed("CobolLevel01", "Function", { bold = true })
  themed("CobolHierarchyHint", "Special", { italic = true })
  themed("CobolSizeHint", "Number", { bold = true })
  themed("CobolRecordSizeHint", "String", { bold = true })

  -- 72-column overflow: use the theme's error surface instead of fixed red.
  local error_msg = hl("ErrorMsg")
  vim.api.nvim_set_hl(0, "CobolColumnOverflow", {
    fg = error_msg.fg or normal.fg,
    bg = error_msg.bg,
    ctermfg = error_msg.ctermfg or normal.ctermfg,
    ctermbg = error_msg.ctermbg,
    undercurl = true,
    sp = error_msg.fg or normal.fg,
    bold = true,
  })

  -- Fallback ColorColumn follows the theme's ColorColumn or CursorLine.
  local colorcolumn = hl("ColorColumn")
  local ruler_col_bg = colorcolumn.bg or cursorline.bg
  if ruler_col_bg then
    vim.api.nvim_set_hl(0, "CobolRulerCol", { bg = ruler_col_bg })
  end
end

-- nvim-ufo overrides 'foldtext' on the windows it manages, so setting ours
-- unconditionally only produces a silent fight in which ufo wins. Detect it and
-- leave fold text to ufo unless the user asks for ours explicitly.
local function ufo_manages_folds(bufnr)
  local ok, ufo = pcall(require, "ufo")
  if not ok or type(ufo) ~= "table" then
    return false
  end
  for _, name in ipairs({ "is_enabled", "isEnabled" }) do
    if type(ufo[name]) == "function" then
      local ok_call, enabled = pcall(ufo[name], bufnr)
      if ok_call then
        return enabled ~= false
      end
    end
  end
  -- ufo is loaded but exposes no per-buffer query: assume it manages folds.
  return package.loaded["ufo"] ~= nil
end

local function apply_foldtext(win, bufnr)
  local mode = M.config.folding and M.config.folding.foldtext
  if mode == false or mode == "off" then
    -- Restore Neovim's default fold text if a previous configuration change
    -- installed ours; otherwise leave the option untouched.
    if vim.wo[win].foldtext:find("cobol.folding", 1, true) then
      vim.wo[win].foldtext = "foldtext()"
    end
    return
  end
  if mode ~= "plugin" and ufo_manages_folds(bufnr) then
    return
  end
  vim.wo[win].foldtext = "v:lua.require('cobol.folding').foldtext()"
end

local function setup_folding(bufnr, win)
  if not M.config.folding or not M.config.folding.enable then
    return
  end
  win = win or vim.api.nvim_get_current_win()
  if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= bufnr then
    return
  end
  vim.wo[win].foldmethod = "expr"
  vim.wo[win].foldexpr = "v:lua.require('cobol.folding').foldexpr(v:lnum)"
  vim.wo[win].foldenable = true
  -- ufo lazy-loads on BufReadPost, which can land after this FileType handler;
  -- re-check on the next tick so the negotiated owner of fold text is stable.
  apply_foldtext(win, bufnr)
  vim.schedule(function()
    if vim.api.nvim_win_is_valid(win) then
      apply_foldtext(win, bufnr)
    end
  end)
end

local function setup_comment_syntax(bufnr)
  -- Vim's built-in COBOL syntax does not enable free-format *> comments by
  -- default. Add explicit whole-line rules for both comment conventions so
  -- they remain comments even when the default COBOL syntax is in use.
  pcall(vim.api.nvim_buf_call, bufnr, function()
    vim.cmd([[syntax match cobolNvimComment /^.\{6}[*\/].*$/]])
    vim.cmd([[syntax match cobolNvimComment /^\s*\*>.*$/]])
  end)
end

-- 解析当前行在 COBOL 架构中的面包屑路径
function M.get_breadcrumb(bufnr, cursor_row)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  cursor_row = cursor_row or vim.api.nvim_win_get_cursor(0)[1]

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, cursor_row, false)
  if not lines or #lines == 0 then
    return nil, "CobolBreadcrumbProc"
  end

  local div, sec, para
  local current_line = lines[cursor_row] or ""

  -- 向上扫描定位当前所属的 Division, Section 和 Paragraph
  for i = #lines, 1, -1 do
    local line = lines[i]
    -- 跳过固定格式注释行（第 7 列为 * 或 /）
    if not (line:len() >= 7 and (line:sub(7, 7) == "*" or line:sub(7, 7) == "/")) then
      local trimmed = vim.trim(line)

      if not div then
        local d = trimmed:match("^([%w%-]+)%s+DIVISION%s*%.")
        if d then
          div = d
        end
      end

      if not sec then
        local s = trimmed:match("^([%w%-]+)%s+SECTION%s*%.")
        if s then
          sec = s
        end
      end

      if not para and (not div or div == "PROCEDURE") then
        -- COBOL 段落名必须顶格写在 Area A（前导 7 个空格）并以 '.' 结尾
        local p = line:match("^%s%s%s%s%s%s%s([%w%-]+)%.%s*$")
        if not p then
          p = trimmed:match("^([%w%-]+)%.%s*$")
        end
        if p and not p:find("SECTION") and not p:find("DIVISION") and not p:match("^END%-") and p ~= "EXIT" and p ~= "FILE-CONTROL" then
          para = p
        end
      end
    end

    if div then
      break
    end
  end

  div = div or "COBOL"
  local parts = {}
  local hl_group = "CobolBreadcrumbProc"

  if div == "PROCEDURE" then
    hl_group = "CobolBreadcrumbProc"
    table.insert(parts, "PROCEDURE")
    if sec then
      table.insert(parts, (sec:gsub("%-SECTION$", "")))
    end
    if para then
      table.insert(parts, para)
    end
  elseif div == "DATA" then
    hl_group = "CobolBreadcrumbData"
    table.insert(parts, "DATA")
    if sec then
      table.insert(parts, (sec:gsub("%-SECTION$", "")))
    end

    -- 如果光标正在某字段上，显示其数据层级路径 (01 RECORD > 05 FIELD > 88 COND)
    local cur_lvl, cur_name = current_line:match("^%s*(%d%d)%s+([%w%-]+)")
    if cur_lvl then
      local target_lvl = tonumber(cur_lvl)
      local data_trail = { cur_lvl .. " " .. cur_name }
      for j = cursor_row - 1, 1, -1 do
        local l = lines[j]
        local lvl_str, name = l:match("^%s*(%d%d)%s+([%w%-]+)")
        if lvl_str then
          local lvl = tonumber(lvl_str)
          if lvl < target_lvl then
            table.insert(data_trail, 1, name)
            target_lvl = lvl
            if lvl == 1 then
              break
            end
          end
        end
        if l:find("SECTION%s*%.") or l:find("DIVISION%s*%.") then
          break
        end
      end
      if #data_trail > 0 then
        table.insert(parts, table.concat(data_trail, " > "))
      end
    end
  elseif div == "ENVIRONMENT" then
    hl_group = "CobolBreadcrumbEnv"
    table.insert(parts, "ENV")
    if sec then
      table.insert(parts, (sec:gsub("%-SECTION$", "")))
    end
  elseif div == "IDENTIFICATION" then
    hl_group = "CobolBreadcrumbId"
    table.insert(parts, "IDENT")
    local prog_id = nil
    for _, l in ipairs(lines) do
      local p = l:match("PROGRAM%-ID%s*%.%s*([%w%-]+)")
      if p then
        prog_id = p
        break
      end
    end
    if prog_id then
      table.insert(parts, prog_id)
    end
  else
    table.insert(parts, div)
  end

  return table.concat(parts, " > "), hl_group
end

-- Winbar is rendered on a single line, so an over-long breadcrumb used to be
-- truncated by Neovim and the visible part was the tail of unrelated source
-- text. Keep the innermost parts and clip the rest instead.
local function winbar_text(text)
  return (text:gsub("%%", "%%%%"))
end

local function clip_parts(parts, budget)
  local full = table.concat(parts, " > ")
  if vim.api.nvim_strwidth(full) <= budget then
    return full
  end
  budget = budget - 4 -- room for the leading "… > "
  local kept = {}
  local width = 0
  for i = #parts, 1, -1 do
    local part = parts[i]
    local cost = vim.api.nvim_strwidth(part) + (#kept > 0 and 3 or 0)
    if width + cost > budget and #kept > 0 then
      break
    end
    table.insert(kept, 1, part)
    width = width + cost
  end
  return "… > " .. table.concat(kept, " > ")
end

local function breadcrumb_highlight(parts)
  if not parts[1] then
    return "CobolBreadcrumbProc"
  end
  local division = parts[1]
  if division:find("DATA", 1, true) then
    return "CobolBreadcrumbData"
  elseif division:find("ENVIRONMENT", 1, true) then
    return "CobolBreadcrumbEnv"
  elseif division:find("IDENTIFICATION", 1, true) then
    return "CobolBreadcrumbId"
  end
  return "CobolBreadcrumbProc"
end

-- Waiting closures for the winbar's right edge, innermost first.
local function waiting_closure_parts(win_id, bufnr, budget)
  if not M.config.show_waiting_closures then
    return {}
  end
  local pos = vim.api.nvim_win_get_cursor(win_id)
  local stack = require("cobol.ast").closure_stack(bufnr, pos[1] - 1, pos[2])
  local kept = {}
  local width = 0
  for _, entry in ipairs(stack) do
    local cost = vim.api.nvim_strwidth(entry) + (#kept > 0 and 3 or 0)
    if width + cost > budget and #kept > 0 then
      break
    end
    kept[#kept + 1] = entry
    width = width + cost
  end
  if #kept < #stack then
    kept[#kept + 1] = "…"
  end
  return kept
end

-- The window whose breadcrumb to render. While Neovim draws a statusline or
-- winbar, g:statusline_winid is the window being drawn, which is not necessarily
-- the current one (splits, sidebars); prefer it when it shows COBOL source.
local function cobol_window()
  local candidates = {}
  local statusline_win = vim.g.statusline_winid
  if type(statusline_win) == "number" and statusline_win > 0 and vim.api.nvim_win_is_valid(statusline_win) then
    candidates[#candidates + 1] = statusline_win
  end
  local current = vim.api.nvim_get_current_win()
  if current and vim.api.nvim_win_is_valid(current) then
    candidates[#candidates + 1] = current
  end
  for _, win in ipairs(candidates) do
    local win_ft = vim.bo[vim.api.nvim_win_get_buf(win)].filetype
    if win_ft == "cobol" or win_ft == "cbl" or win_ft == "cob" then
      return win
    end
  end
  return candidates[1]
end

-- 动态计算并返回 Winbar 标尺 + 面包屑字符串（精准对齐代码列）
function M.get_winbar()
  if not M.state.enabled or not M.config.show_winbar then
    return ""
  end

  local win_id = cobol_window()
  if not win_id or not vim.api.nvim_win_is_valid(win_id) then
    return ""
  end

  local bufnr = vim.api.nvim_win_get_buf(win_id)
  local ft = vim.bo[bufnr].filetype
  if ft ~= "cobol" and ft ~= "cbl" and ft ~= "cob" then
    return ""
  end

  local ok, wininfo = pcall(vim.fn.getwininfo, win_id)
  local textoff = 0
  if ok and wininfo and wininfo[1] then
    textoff = wininfo[1].textoff or 0
  end

  local width = vim.api.nvim_win_get_width(win_id)
  local avail = math.max(20, width - textoff - 2)

  local crumb_parts = {}
  local hl_group = "CobolBreadcrumbProc"
  if M.config.show_breadcrumbs then
    local pos = vim.api.nvim_win_get_cursor(win_id)
    local ok_chain, parts = pcall(require("cobol.ast").chain, bufnr, pos[1] - 1, pos[2])
    if ok_chain and parts and #parts > 0 then
      crumb_parts = parts
      hl_group = breadcrumb_highlight(parts)
    end
  end

  if #crumb_parts == 0 then
    return ""
  end

  -- The breadcrumb is the primary signal: give it the space it needs and keep
  -- waiting closures only in what is left over, dropping them when there is no
  -- room instead of squeezing the chain down to its last part.
  local crumb_need = vim.api.nvim_strwidth(table.concat(crumb_parts, " > ")) + 4
  local waiting_budget = avail - crumb_need - 6
  local waiting_text = ""
  if waiting_budget >= 16 then
    local waiting = waiting_closure_parts(win_id, bufnr, waiting_budget)
    local candidate = waiting[1] and table.concat(waiting, "  ") or ""
    if candidate ~= "" and vim.api.nvim_strwidth(candidate) + 4 <= waiting_budget then
      waiting_text = candidate
    end
  end
  local crumb_budget = avail
    - (waiting_text ~= "" and (vim.api.nvim_strwidth(waiting_text) + 4) or 0)
    - 4

  local pad = string.rep(" ", textoff)
  local winbar = pad
    .. "%#"
    .. hl_group
    .. "#[ "
    .. winbar_text(clip_parts(crumb_parts, math.max(12, crumb_budget)))
    .. " ]%*"
  if waiting_text ~= "" then
    winbar = winbar .. "%=" .. "%#CobolWaitingClosure#⌫ " .. winbar_text(waiting_text) .. " "
  end
  return winbar
end

-- 更新 DATA DIVISION 当前光标行的宿主回溯虚拟提示 (← 05 PARENT)
function M.update_hierarchy_hint(bufnr, win_id)
  if not M.state.enabled or not M.config.show_hierarchy_hint then
    return
  end
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  win_id = win_id or vim.api.nvim_get_current_win()

  vim.api.nvim_buf_clear_namespace(bufnr, M.ns_hint, 0, -1)

  local pos = vim.api.nvim_win_get_cursor(win_id)
  local row = pos[1]
  local line = vim.api.nvim_get_current_line()

  local cur_lvl, cur_name = line:match("^%s*(%d%d)%s+([%w%-]+)")
  if not cur_lvl then
    return
  end

  local lvl_num = tonumber(cur_lvl)
  -- 仅对从属级别（88 或 02-49）寻找并展示上级结构
  if lvl_num == 1 or lvl_num == 77 then
    return
  end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, row - 1, false)
  local parent_item, root_item
  local target_lvl = lvl_num

  for i = #lines, 1, -1 do
    local l = lines[i]
    local l_num_str, l_name = l:match("^%s*(%d%d)%s+([%w%-]+)")
    if l_num_str then
      local l_num = tonumber(l_num_str)
      if l_num < target_lvl then
        if not parent_item then
          parent_item = l_num_str .. " " .. l_name
        end
        if l_num == 1 then
          root_item = "01 " .. l_name
          break
        end
        target_lvl = l_num
      end
    end
    if l:find("SECTION%s*%.") or l:find("DIVISION%s*%.") then
      break
    end
  end

  if parent_item then
    local hint_text = "  ← " .. parent_item
    if root_item and root_item ~= parent_item then
      hint_text = hint_text .. " (" .. root_item .. ")"
    end

    pcall(vim.api.nvim_buf_set_extmark, bufnr, M.ns_hint, row - 1, 0, {
      virt_text = { { hint_text, "CobolHierarchyHint" } },
      virt_text_pos = "eol",
      hl_mode = "combine",
    })
  end
end

local function is_cobol_buf(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return false
  end
  local ft = vim.bo[bufnr].filetype
  return ft == "cobol" or ft == "cbl" or ft == "cob"
end

-- 清除窗口的 COBOL 匹配高亮
local function clear_matches(win_id)
  if win_id and vim.api.nvim_win_is_valid(win_id) then
    local w = vim.w[win_id]
    if w.cobol_overflow_match then
      pcall(vim.fn.matchdelete, w.cobol_overflow_match, win_id)
      w.cobol_overflow_match = nil
    end
    if w.cobol_lvl88_match then
      pcall(vim.fn.matchdelete, w.cobol_lvl88_match, win_id)
      w.cobol_lvl88_match = nil
    end
    if w.cobol_cond_match then
      pcall(vim.fn.matchdelete, w.cobol_cond_match, win_id)
      w.cobol_cond_match = nil
    end
    if w.cobol_lvl01_match then
      pcall(vim.fn.matchdelete, w.cobol_lvl01_match, win_id)
      w.cobol_lvl01_match = nil
    end

    -- 兜底清理：防止任何 Cobol 高亮匹配残留或跨窗口泄漏
    local ok, matches = pcall(vim.fn.getmatches, win_id)
    if ok and type(matches) == "table" then
      for _, m in ipairs(matches) do
        if m.group and vim.startswith(m.group, "Cobol") then
          pcall(vim.fn.matchdelete, m.id, win_id)
        end
      end
    end
  end
end

-- 设置匹配高亮（72列越界 + Level 88 + Level 01）
local function setup_matches(win_id)
  if not M.state.enabled or not win_id or not vim.api.nvim_win_is_valid(win_id) then
    return
  end

  local bufnr = vim.api.nvim_win_get_buf(win_id)
  if not is_cobol_buf(bufnr) then
    clear_matches(win_id)
    return
  end

  clear_matches(win_id)

  -- 1. 72 列越界检测
  if M.config.highlight_overflow then
    local pattern_overflow = [[^\%([^\n]\{6}[*\/]\|[ \t]*\*>\)\@!.\{6}[^*/].\{-}\%>72v\S\+]]
    local ok, id = pcall(vim.fn.matchadd, "CobolColumnOverflow", pattern_overflow, 15, -1, { window = win_id })
    if ok and id then
      vim.w[win_id].cobol_overflow_match = id
    end
  end

  -- 2. Level 88 与 01 级结构高亮
  if M.config.highlight_levels then
    local code_prefix = [[^\%([^\n]\{6}[*\/]\|[ \t]*\*>\)\@!.*\zs]]

    -- 88 级标志（优先于常规代码行）
    local ok1, id1 = pcall(vim.fn.matchadd, "CobolLevel88", code_prefix .. [[\<88\>]], 22, -1, { window = win_id })
    if ok1 and id1 then
      vim.w[win_id].cobol_lvl88_match = id1
    end

    -- 88 级条件名 (例如 88 EOF-YES)
    local ok2, id2 = pcall(vim.fn.matchadd, "CobolConditionName", code_prefix .. [[\%(\<88\>\s\+\)\@<=[A-Za-z0-9\-]\+]], 22, -1, { window = win_id })
    if ok2 and id2 then
      vim.w[win_id].cobol_cond_match = id2
    end

    -- 01 顶级记录号
    local ok3, id3 = pcall(vim.fn.matchadd, "CobolLevel01", code_prefix .. [[\<01\>\ze\s\+[A-Za-z0-9\-]\+]], 22, -1, { window = win_id })
    if ok3 and id3 then
      vim.w[win_id].cobol_lvl01_match = id3
    end
  end
end

-- 快捷跳转到指定列（1-based）
function M.jump_to_col(target_col)
  local pos = vim.api.nvim_win_get_cursor(0)
  local row = math.max(1, pos[1])
  local line = vim.api.nvim_get_current_line()
  local len = #line

  -- 若当前行短于目标列，补足空格让光标顺利定位
  if len < target_col - 1 then
    local pad = string.rep(" ", (target_col - 1) - len)
    line = line .. pad
    vim.api.nvim_set_current_line(line)
  end

  local target_byte_col = math.max(0, target_col - 1)
  pcall(vim.api.nvim_win_set_cursor, 0, { row, target_byte_col })
end

-- 智能第 7 列注释切换（支持单行及 Visual 模式多行）
function M.toggle_comment(line1, line2)
  line1 = line1 or vim.api.nvim_win_get_cursor(0)[1]
  line2 = line2 or line1
  if line1 > line2 then line1, line2 = line2, line1 end
  local bufnr = vim.api.nvim_get_current_buf()
  local source_format = M.detect_format(bufnr)

  local lines = vim.api.nvim_buf_get_lines(bufnr, line1 - 1, line2, false)
  local new_lines = {}

  -- 空白行只是排版，不参与注释状态判断，也不添加指示符。
  local all_commented = true
  local has_source_line = false
  for _, line in ipairs(lines) do
    if not line:match("^%s*$") then
      has_source_line = true
      if source_format == "free" then
        if not line:match("^%s*%*>") then
          all_commented = false
          break
        end
      elseif #line >= 7 then
        local ind = line:sub(7, 7)
        if ind ~= "*" and ind ~= "/" then
          all_commented = false
          break
        end
      else
        all_commented = false
        break
      end
    end
  end
  if not has_source_line then return end

  for _, line in ipairs(lines) do
    if line:match("^%s*$") then
      table.insert(new_lines, line)
    else
      local new_line = line
      if source_format ~= "free" and #new_line < 6 then
        new_line = new_line .. string.rep(" ", 6 - #new_line)
      end

      if source_format == "free" then
        local indent = new_line:match("^(%s*)") or ""
        local body = new_line:sub(#indent + 1)
        if all_commented then
          body = body:gsub("^%*>%s?", "", 1)
          new_line = indent .. body
        elseif not body:match("^%*>") then
          new_line = indent .. "*> " .. body
        end
      elseif all_commented then
        -- 取消注释：第 7 列设为空格
        if #new_line >= 7 then
          new_line = new_line:sub(1, 6) .. " " .. new_line:sub(8)
        end
      else
        -- 添加注释：第 7 列设为 *
        if #new_line == 6 then
          new_line = new_line .. "*"
        else
          new_line = new_line:sub(1, 6) .. "*" .. new_line:sub(8)
        end
      end
      table.insert(new_lines, new_line)
    end
  end

  vim.api.nvim_buf_set_lines(bufnr, line1 - 1, line2, false, new_lines)
end

-- nvim_win_get_cursor()[2] is the zero-based byte offset *before* the next
-- inserted character. The one-based insertion column includes tab expansion.
local function tab_position()
  if M.detect_format(0) ~= "fixed" then return nil end
  local line = vim.api.nvim_get_current_line()
  local prefix = line:sub(1, vim.api.nvim_win_get_cursor(0)[2])
  if not prefix:match("^[ \t]*$") then return nil end
  return vim.fn.strdisplaywidth(prefix) + 1, prefix
end

function M.smart_tab()
  local col = tab_position()
  if not col then return nil end
  local target = col < 7 and 7 or col == 7 and 8 or col < 12 and 12 or nil
  local sw = vim.bo.shiftwidth > 0 and vim.bo.shiftwidth or 4
  return string.rep(" ", target and target - col or sw)
end

function M.smart_backtab()
  local col, prefix = tab_position()
  if not col then return nil end
  local sw = vim.bo.shiftwidth > 0 and vim.bo.shiftwidth or 4
  local target = col > 12 and math.max(12, col - sw)
    or col > 8 and 8 or col > 7 and 7 or 1
  -- Rebuild only whitespace before the cursor; suffix/source text is untouched.
  return string.rep("<BS>", #prefix) .. string.rep(" ", target - 1)
end

-- 挂载到 COBOL 缓冲区
function M.attach(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end

  setup_comment_syntax(bufnr)
  setup_folding(bufnr)
  if M.detect_format(bufnr) == "fixed" then
    require("cobol.indent").setup(bufnr)
  end

  -- 设置贯穿标尺：默认关闭 colorcolumn 背景色块；仅当显式要求时才开启
  vim.b[bufnr].cobol_orig_colorcolumn = vim.opt_local.colorcolumn:get()
  if M.config.show_colorcolumn and M.state.enabled then
    vim.opt_local.colorcolumn = table.concat(M.config.columns, ",")
  else
    vim.opt_local.colorcolumn = ""
  end

  -- 激活 Winbar 标尺与面包屑
  if M.config.show_winbar and M.state.enabled then
    vim.b[bufnr].cobol_orig_winbar = vim.wo.winbar
    vim.wo.winbar = "%!v:lua.require'cobol'.get_winbar()"
  end


  -- 激活 ISPF Smart CAPS 模式
  if M.config.caps_mode and M.state.enabled then
    pcall(function() require("cobol.caps").enable() end)
  end

  -- 禁用当前 COBOL 缓冲区的通用缩进线（如 indent-blankline）
  if M.config.disable_indent_guide then
    local ok_ibl, ibl = pcall(require, "ibl")
    if ok_ibl and ibl.setup_buffer then
      pcall(ibl.setup_buffer, bufnr, { enabled = false })
    end
  end

  -- 设置匹配高亮与提示（仅针对显示该 COBOL 缓冲区的窗口）
  for _, win_id in ipairs(vim.fn.win_findbuf(bufnr)) do
    setup_matches(win_id)
    M.update_hierarchy_hint(bufnr, win_id)
    if M.config.show_pic_size then
      local ok_calc, calc = pcall(require, "cobol.calculator")
      if ok_calc and calc.update_cursor_hint then
        calc.update_cursor_hint(bufnr, win_id)
      end
    end
  end

  -- 注册快捷键
  if M.config.keymaps then
    local ok_nav, nav = pcall(require, "cobol.navigation")
    if ok_nav and nav.setup_keymaps then
      nav.setup_keymaps(bufnr)
    end

    local ok_calc, calc = pcall(require, "cobol.calculator")
    if ok_calc and calc.setup_keymaps then
      calc.setup_keymaps(bufnr)
    end

    local ok_diag, diag = pcall(require, "cobol.diagnostics")
    if ok_diag and diag.setup_keymaps then
      diag.setup_keymaps(bufnr)
    end

    local map = function(mode, lhs, rhs, desc)
      vim.keymap.set(mode, lhs, rhs, { buffer = bufnr, silent = true, desc = desc })
    end

    -- 列跳转快捷键
    map("n", "g7", function() M.jump_to_col(7) end, "COBOL: Jump to Indicator (Col 7)")
    map("n", "g8", function() M.jump_to_col(8) end, "COBOL: Jump to Area A (Col 8)")
    map("n", "g12", function() M.jump_to_col(12) end, "COBOL: Jump to Area B (Col 12)")
    map("n", "g73", function() M.jump_to_col(73) end, "COBOL: Jump to Identification (Col 73)")

    -- 第 7 列注释切换快捷键
    map("n", "gcc", function()
      local first = vim.api.nvim_win_get_cursor(0)[1]
      M.toggle_comment(first, first + vim.v.count1 - 1)
    end, "COBOL: Toggle Col 7 Comment (*)")
    map("n", "<leader>c*", function() M.toggle_comment() end, "COBOL: Toggle Col 7 Comment (*)")
    local toggle_visual_comment = function()
      -- 可视模式映射执行时，'< 和 '> 可能仍指向上一次选择。
      local start_line = vim.fn.line("v")
      local end_line = vim.api.nvim_win_get_cursor(0)[1]
      M.toggle_comment(start_line, end_line)
    end
    map("x", "gc", toggle_visual_comment, "COBOL: Toggle Col 7 Comment on Selection")
    map("x", "<leader>c*", toggle_visual_comment, "COBOL: Toggle Col 7 Comment on Selection")

    -- IBM z/OS ISPF Mainframe Keymaps
    map({ "n", "v" }, "<leader>ch", "<cmd>CobolHex<CR>", "COBOL: Inspect Hex / EBCDIC / COMP-3")
    map("n", "<leader>cc", "<cmd>CobolCapsToggle<CR>", "COBOL: Toggle Smart CAPS")

    -- Buffer mappings also work when the optional completion plugin is absent.
    if M.config.smart_tab then
      vim.keymap.set("i", "<Tab>", function()
        return M.smart_tab() or "<Tab>"
      end, { buffer = bufnr, expr = true, silent = true, desc = "COBOL: Smart Align Tab" })
      vim.keymap.set("i", "<S-Tab>", function()
        return M.smart_backtab() or "<C-d>"
      end, { buffer = bufnr, expr = true, silent = true, desc = "COBOL: Reverse Align Tab" })
    end
  end

  -- 首次载入时触发异步语法飞检
  local diag_cfg = (M.config and M.config.diagnostics) or {}
  if diag_cfg.enable then
    local ok_diag, diag = pcall(require, "cobol.diagnostics")
    if ok_diag and diag.lint then
      diag.lint(bufnr)
    end
  end
end

-- 从缓冲区卸载
function M.detach(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end

  -- 还原 colorcolumn
  local orig_cc = vim.b[bufnr].cobol_orig_colorcolumn
  if orig_cc ~= nil then
    vim.opt_local.colorcolumn = orig_cc
  else
    vim.opt_local.colorcolumn = ""
  end

  -- 还原 winbar
  local orig_wb = vim.b[bufnr].cobol_orig_winbar
  if orig_wb ~= nil then
    vim.wo.winbar = orig_wb
  else
    vim.wo.winbar = ""
  end

  -- 还原 indent-blankline
  if M.config.disable_indent_guide then
    local ok_ibl, ibl = pcall(require, "ibl")
    if ok_ibl and ibl.setup_buffer then
      pcall(ibl.setup_buffer, bufnr, { enabled = true })
    end
  end

  -- 清除匹配高亮与提示
  for _, win_id in ipairs(vim.fn.win_findbuf(bufnr)) do
    clear_matches(win_id)
  end
  vim.api.nvim_buf_clear_namespace(bufnr, M.ns_hint, 0, -1)
  pcall(vim.api.nvim_buf_clear_namespace, bufnr, vim.api.nvim_create_namespace("cobol_nvim_calc"), 0, -1)
  pcall(vim.api.nvim_buf_clear_namespace, bufnr, vim.api.nvim_create_namespace("cobol_nvim_data_markers"), 0, -1)

  -- 清除诊断与任务
  local ok_diag, diag = pcall(require, "cobol.diagnostics")
  if ok_diag and diag.clear then
    diag.clear(bufnr)
  end
end

-- 全局开启
function M.enable()
  M.state.enabled = true
  M.setup_highlights()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    local ft = vim.bo[buf].filetype
    if ft == "cobol" or ft == "cbl" or ft == "cob" then
      M.attach(buf)
    end
  end
  vim.cmd("redraw")
  vim.notify("cobol.nvim: Enabled", vim.log.levels.INFO)
end

-- 全局关闭
function M.disable()
  M.state.enabled = false
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    local ft = vim.bo[buf].filetype
    if ft == "cobol" or ft == "cbl" or ft == "cob" then
      M.detach(buf)
    end
  end
  vim.cmd("redraw")
  vim.notify("cobol.nvim: Disabled", vim.log.levels.INFO)
end

-- 开关切换
function M.toggle()
  if M.state.enabled then
    M.disable()
  else
    M.enable()
  end
end

-- 注册基于虚拟文本的细线标尺 Decoration Provider
local function setup_line_ruler()
  vim.api.nvim_set_decoration_provider(M.ns_ruler, {
    on_win = function(_, win, buf, toprow, botrow)
      if not M.state.enabled or not M.config.show_lines then
        return false
      end
      if not vim.api.nvim_buf_is_valid(buf) then
        return false
      end
      local ft = vim.bo[buf].filetype
      if ft ~= "cobol" and ft ~= "cbl" and ft ~= "cob" then
        return false
      end
      return true
    end,
    on_line = function(_, win, buf, row)
      local lines = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)
      if not lines or #lines == 0 then
        return
      end
      local line = lines[1]
      local line_len = #line
      local char = M.config.char or "│"

      local ok_ast, ast = pcall(require, "cobol.ast")
      local ascope = ok_ast and ast.active_scope
      local in_scope = ascope and ascope.bufnr == buf and row > ascope.start_row and row < ascope.close_row

      for _, col in ipairs(M.config.columns) do
        -- If an active control structure is drawing its scope guide line at this column,
        -- do not overwrite the dashed scope guide with the solid column ruler.
        if not (in_scope and (col - 1 == ascope.col)) then
          local should_draw = false
          if line_len < col then
            should_draw = true
          else
            local b = line:byte(col)
            if b == 32 or b == 9 then
              should_draw = true
            end
          end

          if should_draw then
            local hl = (col == 7) and "CobolRulerLineInd" or "CobolRulerLine"
            vim.api.nvim_buf_set_extmark(buf, M.ns_ruler, row, 0, {
              virt_text = { { char, hl } },
              virt_text_win_col = col - 1,
              -- Preserve CursorColumn/CursorLine beneath every guide cell.
              hl_mode = "combine",
              ephemeral = true,
            })
          end
        end
      end
    end,
  })
end

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", M.config, opts or {})

  M.setup_highlights()
  require("cobol.ast").setup_highlights()
  pcall(require("cobol.ast").ensure_parser)
  setup_line_ruler()

  -- 创建用户命令
  vim.api.nvim_create_user_command("CobolGuideToggle", function()
    M.toggle()
  end, { desc = "Toggle COBOL fixed-format guide" })

  vim.api.nvim_create_user_command("CobolGuideEnable", function()
    M.enable()
  end, { desc = "Enable COBOL fixed-format guide" })

  vim.api.nvim_create_user_command("CobolGuideDisable", function()
    M.disable()
  end, { desc = "Disable COBOL fixed-format guide" })

  vim.api.nvim_create_user_command("CobolToggleComment", function(args)
    M.toggle_comment(args.line1, args.line2)
  end, { range = true, desc = "Toggle COBOL comment for source format" })

  vim.api.nvim_create_user_command("CobolGotoDef", function()
    require("cobol.navigation").goto_definition()
  end, { desc = "COBOL: Jump to definition (paragraph/data)" })

  vim.api.nvim_create_user_command("CobolGotoCopybook", function()
    require("cobol.navigation").goto_copybook()
  end, { desc = "COBOL: Open copybook file" })

  vim.api.nvim_create_user_command("CobolPreview", function()
    require("cobol.navigation").hover_preview()
  end, { desc = "COBOL: Preview definition or copybook under cursor" })

  vim.api.nvim_create_user_command("CobolCalcRecord", function()
    require("cobol.calculator").show_record_layout()
  end, { desc = "COBOL: Calculate memory layout and total byte size of 01 record" })

  vim.api.nvim_create_user_command("CobolFormatCase", function(args)
    local start_line = args.line1
    local end_line = args.line2
    if args.range == 0 then
      start_line = 1
      end_line = vim.api.nvim_buf_line_count(0)
    end
    local changed = require("cobol.formatter").format_range(0, start_line, end_line)
    vim.notify(string.format("COBOL: formatted %d line(s)", changed), vim.log.levels.INFO)
  end, { range = true, desc = "COBOL: Uppercase reserved words" })

  vim.api.nvim_create_user_command("CobolLint", function()
    require("cobol.diagnostics").lint(nil, { interactive = true })
  end, { desc = "COBOL: Run real-time GnuCOBOL syntax check (cobc)" })

  vim.api.nvim_create_user_command("CobolQuickfix", function()
    require("cobol.diagnostics").open_quickfix()
  end, { desc = "COBOL: Open diagnostics Quickfix list" })

  vim.api.nvim_create_user_command("CobolDiagnosticsToggle", function()
    if M.config.diagnostics then
      M.config.diagnostics.enable = not M.config.diagnostics.enable
      local status = M.config.diagnostics.enable and "Enabled" or "Disabled"
      if not M.config.diagnostics.enable then
        require("cobol.diagnostics").clear()
      else
        require("cobol.diagnostics").lint(nil, { interactive = true })
      end
      vim.notify("COBOL Diagnostics: " .. status, vim.log.levels.INFO)
    end
  end, { desc = "COBOL: Toggle GnuCOBOL diagnostics linter" })

  -- IBM z/OS ISPF Mainframe Enhancements

  vim.api.nvim_create_user_command("CobolHex", function(args)
    local hex = require("cobol.hex")
    local text = ""
    if args.args and args.args ~= "" then
      text = args.args
    elseif args.range == 2 then
      local start_pos = vim.fn.getpos("'<")
      local end_pos = vim.fn.getpos("'>")
      local lines = vim.api.nvim_buf_get_text(0, start_pos[2] - 1, start_pos[3] - 1, end_pos[2] - 1, end_pos[3], {})
      text = table.concat(lines, "\n")
    else
      local cword = vim.fn.expand("<cword>")
      if cword and cword ~= "" then
        text = cword
      else
        text = vim.api.nvim_get_current_line()
      end
    end
    hex.inspect_interactive(text)
  end, { range = true, nargs = "?", desc = "COBOL: Inspect EBCDIC/ASCII Nibbles and COMP-3 Decimal" })

  vim.api.nvim_create_user_command("CobolRenum", function(args)
    local start_num = 100
    local step_num = 100
    local label = nil
    local tokens = vim.split(args.args or "", "%s+", { trimempty = true })
    if tokens[1] then start_num = tonumber(tokens[1]) or start_num end
    if tokens[2] then step_num = tonumber(tokens[2]) or step_num end
    if tokens[3] then label = tokens[3] end

    local start_l = (args.range == 2) and args.line1 or 1
    local end_l = (args.range == 2) and args.line2 or vim.api.nvim_buf_line_count(0)
    require("cobol.sequence").renum(0, start_l, end_l, { start = start_num, step = step_num, label = label })
  end, { range = true, nargs = "*", desc = "COBOL: Renumber sequence columns 1-6 [start] [step] [label]" })

  vim.api.nvim_create_user_command("CobolUnnum", function(args)
    local clear_ident = true
    if args.args == "seq" then
      clear_ident = false
    end
    local start_l = (args.range == 2) and args.line1 or 1
    local end_l = (args.range == 2) and args.line2 or vim.api.nvim_buf_line_count(0)
    require("cobol.sequence").unnum(0, start_l, end_l, { clear_ident = clear_ident })
  end, { range = true, nargs = "?", desc = "COBOL: Clear sequence numbers in columns 1-6 [all|seq]" })

  vim.api.nvim_create_user_command("CobolCapsToggle", function()
    require("cobol.caps").toggle()
  end, { desc = "COBOL: Toggle ISPF Smart CAPS input mode" })


  require("cobol.commands").setup()

  -- Folding is window-local, so re-apply it for COBOL buffers that are already
  -- open: `setup()` can run after the first FileType handler (lazy loading, a
  -- second `setup` call, or an override of folding.foldtext).
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local win_buf = vim.api.nvim_win_get_buf(win)
    local win_ft = vim.bo[win_buf].filetype
    if win_ft == "cobol" or win_ft == "cbl" or win_ft == "cob" then
      setup_folding(win_buf, win)
    end
  end

  -- COBOL AST structure integrations
  vim.api.nvim_create_user_command("CobolStructure", function()
    local state = require("cobol.ast").update(0, vim.api.nvim_get_current_win())
    if not state then
      vim.notify("COBOL Tree-sitter parser is unavailable; install tree-sitter-cobol", vim.log.levels.WARN)
      return
    end
    local message = #state.waiting > 0 and table.concat(state.waiting, "\n") or "No open block at cursor"
    vim.notify("Waiting Closures\n" .. message, vim.log.levels.INFO)
  end, { desc = "Show active COBOL AST breadcrumb and waiting closures" })

  local group = vim.api.nvim_create_augroup("CobolNvimGroup", { clear = true })

  vim.api.nvim_create_autocmd({ "FileType" }, {
    group = group,
    pattern = { "cobol", "cbl", "cob" },
    callback = function(ev)
      M.attach(ev.buf)
    end,
  })

  -- blink.cmp is commonly lazy-loaded on InsertEnter. Register here and
  -- retry at InsertEnter so the plugin remains optional and load-order safe.
  vim.api.nvim_create_autocmd("InsertEnter", {
    group = group,
    callback = function()
      M.register_completion()
    end,
  })
  M.register_completion()

  vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter" }, {
    group = group,
    callback = function(ev)
      local win_id = vim.api.nvim_get_current_win()
      if not win_id or not vim.api.nvim_win_is_valid(win_id) then
        return
      end
      if is_cobol_buf(ev.buf) then
        if M.config.show_winbar and M.state.enabled then
          vim.wo[win_id].winbar = "%!v:lua.require'cobol'.get_winbar()"
        end
        setup_matches(win_id)
        M.update_hierarchy_hint(ev.buf, win_id)
        if M.config.show_pic_size then
          local ok_calc, calc = pcall(require, "cobol.calculator")
          if ok_calc and calc.update_cursor_hint then
            calc.update_cursor_hint(ev.buf, win_id)
          end
        end
      else
        clear_matches(win_id)
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, {
    group = group,
    callback = function(ev)
      local win_id = vim.api.nvim_get_current_win()
      if not win_id or not vim.api.nvim_win_is_valid(win_id) then
        return
      end
      if is_cobol_buf(ev.buf) then
        clear_matches(win_id)
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
    group = group,
    callback = function(ev)
      local ft = vim.bo[ev.buf].filetype
      if ft == "cobol" or ft == "cbl" or ft == "cob" then
        pcall(require("cobol.ast").update, ev.buf, vim.api.nvim_get_current_win())
        local win_id = vim.api.nvim_get_current_win()
        M.update_hierarchy_hint(ev.buf, win_id)
        if M.config.show_pic_size then
          local ok_calc, calc = pcall(require, "cobol.calculator")
          if ok_calc and calc.update_cursor_hint then
            calc.update_cursor_hint(ev.buf, win_id)
          end
        end
      end
    end,
  })

  -- 异步语法飞检触发事件
  vim.api.nvim_create_autocmd({ "BufWritePost" }, {
    group = group,
    pattern = "*",
    callback = function(ev)
      if not is_cobol_buf(ev.buf) then return end
      local diag_cfg = (M.config and M.config.diagnostics) or {}
      if diag_cfg.enable and diag_cfg.on_save then
        local ok_diag, diag = pcall(require, "cobol.diagnostics")
        if ok_diag and diag.lint then
          diag.lint(ev.buf)
        end
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = group,
    callback = function(ev)
      local ft = vim.bo[ev.buf].filetype
      if ft == "cobol" or ft == "cbl" or ft == "cob" then
        local diag_cfg = (M.config and M.config.diagnostics) or {}
        if diag_cfg.enable and diag_cfg.on_change then
          local ok_diag, diag = pcall(require, "cobol.diagnostics")
          if ok_diag and diag.lint_debounced then
            diag.lint_debounced(ev.buf)
          end
        end
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "InsertLeave" }, {
    group = group,
    callback = function(ev)
      local ft = vim.bo[ev.buf].filetype
      if ft == "cobol" or ft == "cbl" or ft == "cob" then
        local diag_cfg = (M.config and M.config.diagnostics) or {}
        if diag_cfg.enable and diag_cfg.on_change then
          local ok_diag, diag = pcall(require, "cobol.diagnostics")
          if ok_diag and diag.lint then
            diag.lint(ev.buf)
          end
        end
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "ColorScheme" }, {
    group = group,
    callback = function()
      M.setup_highlights()
      require("cobol.ast").setup_highlights()
    end,
  })

  local current_buf = vim.api.nvim_get_current_buf()
  local current_ft = vim.bo[current_buf].filetype
  if current_ft == "cobol" or current_ft == "cbl" or current_ft == "cob" then
    M.attach(current_buf)
  end
end

return M
