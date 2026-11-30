# frozen_string_literal: true

# The URLs create_upload hands out: one POST stores one file, unattached, as
# the user the URL was issued to. A tool then attaches it by core's token.
#
# The URL is the credential, as a password reset link is. The agent that asked
# for it holds no other one it could send: an OAuth2 token stays inside the
# MCP client. See RedmineMcpPlugin::UploadUrl.
class McpUploadsController < ApplicationController
  include RedmineMcpPlugin::RequestGuards

  # No cookie or header authenticates this request, so there is no ambient
  # credential to forge and no Rails authenticity token to ask for.
  skip_before_action :verify_authenticity_token
  # Would answer 302/403 when login is required, before the URL is looked at.
  skip_before_action :check_if_login_required, raise: false

  before_action :require_endpoint_enabled
  before_action :verify_origin
  before_action :require_writable

  UNUSABLE = 'This upload URL is unknown, expired or already used. Call create_upload for a new one.'

  # Core's AttachmentsController#upload, with the URL in place of the API key.
  def create
    # Checked before the URL is spent, so a wrong request can be sent again.
    # Core asks the same Content-Type: Rails then leaves the body unparsed.
    unless request.media_type == 'application/octet-stream'
      return render_error('Send the file as the raw request body, with Content-Type: application/octet-stream', :not_acceptable)
    end

    body = request.body.respond_to?(:size) ? request.body : request.raw_post
    # The body is an IO, which has a size but no empty?.
    return render_error('The request body is empty: send the bytes of the file', 422) unless body.size.positive?

    user = RedmineMcpPlugin::UploadUrl.consume(params[:token])
    return render_error(UNUSABLE, :not_found) unless user&.active?

    User.current = user
    attachment = Attachment.new(file: body, author: user)
    attachment.filename     = params[:filename].presence || Redmine::Utils.random_hex(16)
    attachment.content_type = Redmine::MimeType.of(attachment.filename) || 'application/octet-stream'
    unless attachment.save
      return render_error("Could not store the file: #{attachment.errors.full_messages.join('; ')}. " \
                          'This URL is now used; call create_upload for a new one.', 422)
    end

    render json: { token: attachment.token, filename: attachment.filename, filesize: attachment.filesize,
                   content_type: attachment.content_type,
                   next: 'Pass the token to add_issue_attachment or add_file to attach the file.' },
           status: :created
  end

  private

  def require_writable
    return unless RedmineMcpPlugin::Settings.read_only?

    render_error('The MCP server is in read-only mode', :forbidden)
  end

  def render_error(message, status)
    render json: { error: message }, status: status
  end
end
