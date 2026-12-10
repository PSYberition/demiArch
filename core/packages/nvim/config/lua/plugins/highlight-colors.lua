-- ─────────────────────────────────────────────────────────────────────────────────────────────
  local R = "brenoprata10/nvim-highlight-colors"
  local M = "nvim-highlight-colors"
-- ─────────────────────────────────────────────────────────────────────────────────────────────
  local D = { -- depens
-- ─────────────────────────────────────────────────────────────────────────────────────────────
} local O = { -- options
-- ─────────────────────────────────────────────────────────────────────────────────────────────
} local C = { -- config
  render = "background",   -- "background", "foreground" or "virtual" (a colored block)
  enable_hex = true,
  enable_short_hex = true,
  enable_rgb = true,
  enable_hsl = true,
  enable_named_colors = false,
-- ─────────────────────────────────────────────────────────────────────────────────────────────
} return { -- commands
  R, dependencies = D, opts = O, config = function()require(M).setup(C)
end } -- ───────────────────────────────────────────────────────────────────────────────────────
