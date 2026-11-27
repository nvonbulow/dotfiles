local M = {}

M.parsers = {
  'bash',
  'c',
  'c_sharp',
  'diff',
  'html',
  'lua',
  'luadoc',
  'markdown',
  'markdown_inline',
  'query',
  'typescript',
  'javascript',
  'vim',
  'vimdoc',
}

function M.has_xcode()
  if vim.fn.has 'macunix' ~= 1 then return false end
  local ok, result = pcall(function() return vim.system({ 'xcodebuild', '-version' }, { text = true }):wait() end)
  return ok and result.code == 0
end

function M.tools()
  local tools = { 'lua-language-server', 'stylua', 'typescript-language-server' }
  if M.has_xcode() then tools[#tools + 1] = 'xcode-build-server' end
  return tools
end

return M
