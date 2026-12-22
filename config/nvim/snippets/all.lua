local ls = require("luasnip")
local s = ls.snippet
local t = ls.text_node
local fmta = require("luasnip.extras.fmt").fmta

return {
  -- em dash
  s({ trig = "---", wordTrig = false }, { t("—") }),
  -- Lorem ipsum
  s(
    { trig = "lipsum" },
    fmta(
      [[
        Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat. Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur. Excepteur sint occaecat cupidatat non proident, sunt in culpa qui officia deserunt mollit anim id est laborum.
        ]],
      {}
    )
  ),
  -- d.o.o.
  s({ trig = "doo" }, { t("d.o.o.") }),
}
