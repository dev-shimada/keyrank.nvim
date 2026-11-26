std = "luajit"
globals = { "vim" }
max_line_length = 120
ignore = {
  "212/_.*", -- unused argument starting with "_"
}
files["tests/**/*_spec.lua"] = {
  std = "+busted",
}
exclude_files = { ".tests/" }
