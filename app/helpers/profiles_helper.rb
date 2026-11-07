# frozen_string_literal: true

module ProfilesHelper
  # Literal client commands shared by the MCP settings summary and the
  # per-client guide page — like the API docs snippets, not translatable text.
  def mcp_claude_command(mcp_url)
    "claude mcp add -s user --transport http gitskiff #{mcp_url}"
  end

  def mcp_codex_config(mcp_url)
    <<~TOML
      # ~/.codex/config.toml
      [mcp_servers.gitskiff]
      url = "#{mcp_url}"
    TOML
  end

  def mcp_codex_login_command
    'codex mcp login gitskiff'
  end
end
