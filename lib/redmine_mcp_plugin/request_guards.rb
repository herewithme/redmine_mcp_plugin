# frozen_string_literal: true

module RedmineMcpPlugin
  # The checks every route of this plugin makes before anything else: the
  # MCP endpoint and the upload URLs it hands out.
  module RequestGuards
    private

    def require_endpoint_enabled
      return if RedmineMcpPlugin::Settings.enabled?

      render json: { error: 'The MCP endpoint is disabled. An administrator can enable it under ' \
                            'Administration > Plugins > Redmine MCP Server.' },
             status: :forbidden
    end

    # The Origin validation the transport spec makes a MUST. It keeps a foreign
    # web page from calling the endpoint through a visitor's browser.
    #
    # Compared with the configured address, not request.base_url: that one is the
    # Host header, and under DNS rebinding it carries the attacker's domain just
    # as the Origin does, so the two would always match.
    #
    # Non-browser MCP clients send no Origin header, so they are unaffected. The
    # cookie-authenticated mode must send one: see McpController#verify_session_request.
    def verify_origin
      origin = request.headers['Origin'].presence
      return if origin.nil?
      return if origin == RedmineMcpPlugin::PublicUrl.origin(request)
      return if RedmineMcpPlugin::Settings.allowed_origins.include?(origin)

      render json: { error: 'Origin not allowed' }, status: :forbidden
    end
  end
end
