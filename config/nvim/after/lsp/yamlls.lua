-- SchemaStore.nvim is only installed when the yaml language is enabled in
-- config/languages.lua; guard so a stray Mason-installed yamlls can't crash startup
local ok, schemastore = pcall(require, "schemastore")

return {
  cmd = { "yaml-language-server", "--stdio" },
  filetypes = { "yaml", "yaml.docker-compose", "yaml.gitlab" },
  root_markers = { ".git" },
  settings = {
    redhat = { telemetry = { enabled = false } },
    yaml = {
      schemas = ok and schemastore.yaml.schemas() or nil,
      keyOrdering = false,
      customTags = {
        -- Home Assistant and ESPHome
        "!secret scalar",
        "!input scalar",
        "!env_var scalar",
        "!include scalar",
        "!include mapping",
        "!include_dir_list scalar",
        "!include_dir_named scalar",
        "!include_dir_merge_list scalar",
        "!include_dir_merge_named scalar",
        "!lambda scalar",
        "!extend scalar",
        "!remove scalar",
        -- Docker Compose
        "!reset scalar",
        "!reset sequence",
        "!reset mapping",
        "!override scalar",
        "!override sequence",
        "!override mapping",
      },
      format = {
        enable = true,
      },
      validate = true,
      schemaStore = {
        enable = false,
        url = "",
      },
    },
  },
}
