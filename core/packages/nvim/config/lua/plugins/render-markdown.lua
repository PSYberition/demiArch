-- ─────────────────────────────────────────────────────────────────────────────────────────────
  local R = "MeanderingProgrammer/render-markdown.nvim"
  local M = "render-markdown"
-- ─────────────────────────────────────────────────────────────────────────────────────────────
  local D = { -- depens
    "nvim-mini/mini.icons",
-- ─────────────────────────────────────────────────────────────────────────────────────────────
} local O = { -- options
-- ─────────────────────────────────────────────────────────────────────────────────────────────
} local C = { -- config
  file_types = { "markdown", },
  render_modes = { "n", "c", "t", },   -- raw text while inserting, rendered otherwise
  html = { enabled = false, },        -- no html, latex or yaml parsers installed, so skip them
  latex = { enabled = false, },
  yaml = { enabled = false, },
-- ─────────────────────────────────────────────────────────────────────────────────────────────
} return { -- commands
  R, dependencies = D, opts = O, config = function()require(M).setup(C)
end } -- ───────────────────────────────────────────────────────────────────────────────────────
