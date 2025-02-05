local utils = require("substitute.utils")
local config = require("substitute.config")

local substitute = {}

substitute.state = {
  register = nil,
  count = nil,
  curpos = nil,
}

function substitute.setup(options)
  config.setup(options)

  if config.options.highlight_substituted_text.enabled then
    substitute.hl_substitute = vim.api.nvim_create_namespace("yanky.substitute")
    substitute.timer = vim.loop.new_timer()
  end

  vim.api.nvim_set_hl(0, "SubstituteSubstituted", { link = "Search", default = true })
  vim.api.nvim_set_hl(0, "SubstituteRange", { link = "Search", default = true })
  vim.api.nvim_set_hl(0, "SubstituteExchange", { link = "Search", default = true })
end

function substitute.operator(options)
  options = options or {}
  substitute.state.register = options.register or vim.v.register
  substitute.state.count = options.count or (vim.v.count > 0 and vim.v.count or 1)
  substitute.state.modifiers = options.modifiers or nil
  if config.options.preserve_cursor_position then
    substitute.state.curpos = vim.api.nvim_win_get_cursor(0)
  end
  vim.o.operatorfunc = "v:lua.require'substitute'.operator_callback"
  vim.api.nvim_feedkeys("g@" .. (options.motion or ""), "ni", false)
end

local H = {}
H.get_region_indent = function(mark_from, mark_to)
  local l_from, l_to = H.get_mark(mark_from)[1], H.get_mark(mark_to)[1]
  local lines = vim.api.nvim_buf_get_lines(0, l_from - 1, l_to, true)
  return H.compute_indent(lines)
end
H.update_indent = function(lines, new_indent)
  -- Replace current indent with new indent without affecting blank lines
  local n_cur_indent = H.compute_indent(lines):len()
  return vim.tbl_map(function(l)
    if l:find("^%s*$") ~= nil then
      return l
    end
    return new_indent .. l:sub(n_cur_indent + 1)
  end, lines)
end
H.compute_indent = function(lines)
  local res_indent, res_indent_width = nil, math.huge
  local blank_indent, blank_indent_width = nil, math.huge
  for _, l in ipairs(lines) do
    local cur_indent = l:match("^%s*")
    local cur_indent_width = cur_indent:len()
    local is_blank = cur_indent_width == l:len()
    if not is_blank and cur_indent_width < res_indent_width then
      res_indent, res_indent_width = cur_indent, cur_indent_width
    elseif is_blank and cur_indent_width < blank_indent_width then
      blank_indent, blank_indent_width = cur_indent, cur_indent_width
    end
  end
  return res_indent or blank_indent or ""
end
function substitute.operator_callback(vmode)
  local marks = utils.get_marks(0, vmode)
  substitute.state.vmode = vmode
  substitute.state.marks = marks

  local substitued_text = utils.text(0, marks.start, marks.finish, vmode)

  local doSubstitution = function(state, _)
    local regcontents = vim.fn.getreg(state.register)
    local regtype = vim.fn.getregtype(state.register)
    local replacement = vim.split(regcontents:rep(substitute.state.count):gsub("\n$", ""), "\n")
    if state.vmode == "line" then
      local init_indent = vim.api.nvim_get_current_line():match("^(%s*)")
      replacement = H.update_indent(replacement, init_indent)
    end
    local subs_marks = utils.substitute_text(0, marks.start, marks.finish, vmode, replacement, regtype)

    vim.api.nvim_buf_set_mark(0, "[", subs_marks[1].start.row, subs_marks[1].start.col, {})
    vim.api.nvim_buf_set_mark(0, "]", subs_marks[#subs_marks].finish.row, subs_marks[#subs_marks].finish.col - 1, {})

    if config.options.highlight_substituted_text.enabled then
      substitute.highlight_substituted_text(subs_marks)
    end
  end

  local modifier = config.get_modifiers(substitute.state) or doSubstitution

  modifier(substitute.state, doSubstitution)

  if config.options.yank_substituted_text then
    vim.fn.setreg(utils.get_default_register(), table.concat(substitued_text, "\n"), utils.get_register_type(vmode))
  end

  if nil ~= substitute.state.curpos and config.options.preserve_cursor_position then
    vim.api.nvim_win_set_cursor(0, substitute.state.curpos)
  end

  if config.options.on_substitute ~= nil then
    config.options.on_substitute({
      marks = marks,
      register = substitute.state.register,
      count = substitute.state.count,
      vmode = vmode,
    })
  end
end

function substitute.line(options)
  options = options or {}
  local count = options.count or (vim.v.count > 0 and vim.v.count or "")
  substitute.operator({
    motion = count .. "_",
    count = 1,
    register = options.register or vim.v.register,
    modifiers = options.modifiers or nil,
  })
end

function substitute.eol(options)
  options = options or {}
  substitute.operator({
    motion = "$",
    register = options.register or vim.v.register,
    count = options.count or (vim.v.count > 0 and vim.v.count or 1),
    modifiers = options.modifiers or nil,
  })
end

function substitute.visual(options)
  options = options or {}
  substitute.state.register = options.register or vim.v.register
  substitute.state.count = options.count or (vim.v.count > 0 and vim.v.count or 1)
  substitute.state.modifiers = options.modifiers or nil

  vim.o.operatorfunc = "v:lua.require'substitute'.operator_callback"
  vim.api.nvim_feedkeys("g@`<", "ni", false)
end

function substitute.highlight_substituted_text(marks)
  substitute.timer:stop()
  vim.api.nvim_buf_clear_namespace(0, substitute.hl_substitute, 0, -1)

  for _, mark in pairs(marks) do
    vim.highlight.range(
      0,
      substitute.hl_substitute,
      "SubstituteSubstituted",
      { mark.start.row - 1, mark.start.col },
      { mark.finish.row - 1, mark.finish.col },
      { inclusive = false, substitute = true }
    )
  end

  substitute.timer:start(
    config.options.highlight_substituted_text.timer,
    0,
    vim.schedule_wrap(function()
      vim.api.nvim_buf_clear_namespace(0, substitute.hl_substitute, 0, -1)
      if require("config.utils").has_namespace("on_yank_visual") then
        pcall(_G.indent_update)
      end
      vim.api.nvim_buf_clear_namespace(0, vim.api.nvim_create_namespace("on_yank_visual"), 0, -1)
    end)
  )
end

return substitute
