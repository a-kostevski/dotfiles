local lang = require("kostevski.utils.lang")

return lang.register({
  name = "markdown",
  filetypes = { "markdown", "markdown.mdx" },
  native_lsp = true, -- after/lsp/marksman.lua handles LSP config
  root_markers = {
    -- Documentation projects
    "index.md",
    "docs/",
    "documentation/",
    -- Static site generators
    "_config.yml", -- Jekyll
    "config.toml", -- Hugo
    "config.yaml",
    "mkdocs.yml", -- MkDocs
    "book.toml", -- mdBook
    ".vuepress/", -- VuePress
    ".vitepress/", -- VitePress
    "gatsby-config.js", -- Gatsby
    "next.config.js", -- Next.js
    "nuxt.config.js", -- Nuxt
    "docusaurus.config.js", -- Docusaurus
    ".docsify/", -- Docsify
    "_sidebar.md", -- Docsify
    -- Wiki
    "wiki/",
    ".wiki/",
    "_wiki/",
    -- Notebook
    "notebook/",
    "notes/",
    -- Blog
    "_posts/",
    "posts/",
    "blog/",
    "content/",
    -- Book/Manual
    "SUMMARY.md", -- GitBook/mdBook
    "manuscript/",
    "chapters/",
    ".git",
  },
  lsp_server = "marksman",
  autoformat = Utils.format.has_prettier_config,
  formatters = {
    list = { "prettierd", "markdown-toc" },
    tools = { "prettierd", "markdown-toc" },
    config = {
      ["markdown-toc"] = {
        condition = function(_, ctx)
          for _, line in ipairs(vim.api.nvim_buf_get_lines(ctx.buf, 0, -1, false)) do
            if line:find("<!%-%- toc %-%->") then
              return true
            end
          end
        end,
      },
    },
  },
  linters = {
    list = { "markdownlint-cli2" },
    tools = { "markdownlint-cli2" },
    config = {
      ["markdownlint-cli2"] = {
        -- Base rules only; a project's own markdownlint config overrides them
        args = { "--config", vim.fn.stdpath("config") .. "/base.markdownlint.jsonc", "-" },
      },
    },
  },
  treesitter_parsers = { "markdown", "markdown_inline" },
  additional_plugins = {
    -- Markdown Preview
    {
      "iamcco/markdown-preview.nvim",
      build = function()
        -- The autoload function only exists once the plugin is on the runtimepath
        require("lazy").load({ plugins = { "markdown-preview.nvim" } })
        vim.fn["mkdp#util#install"]()
      end,
      cmd = { "MarkdownPreviewToggle", "MarkdownPreview", "MarkdownPreviewStop" },
      config = function()
        vim.g.mkdp_filetypes = { "markdown" }
      end,
      ft = { "markdown" },
      keys = {
        {
          "<leader>tp",
          "<cmd>MarkdownPreviewToggle<cr>",
          ft = "markdown",
          desc = "Markdown Preview",
        },
      },
    },
  },
})
