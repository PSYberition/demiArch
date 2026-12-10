-- ─────────────────────────────────────────────────────────────────────────────────────────────
-- Wallpaper colors: matugen writes ~/.local/state/nvim/matugen-theme.lua (Demiarch keeps it out
-- of this folder, so the folder stays yours) and sends SIGUSR1 to reload it.
  local function matugen()
    local path = vim.fn.stdpath"state".."/matugen-theme.lua"
    if vim.uv.fs_stat(path) then pcall(dofile, path) end
  end
-- ─────────────────────────────────────────────────────────────────────────────────────────────
  vim.api.nvim_create_autocmd("Signal", {
    pattern = "SIGUSR1",
    callback = matugen,
  })
-- ─────────────────────────────────────────────────────────────────────────────────────────────
  matugen()
-- ─────────────────────────────────────────────────────────────────────────────────────────────
