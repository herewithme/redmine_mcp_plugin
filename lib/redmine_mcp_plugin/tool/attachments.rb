# frozen_string_literal: true

module RedmineMcpPlugin
  class Tool
    # The file a write attaches: a text file sent in `content`, or any file
    # uploaded to a create_upload URL and named by its `token`.
    module Attachments
      CONTENT_PROPERTY = { 'type' => 'string', 'description' => 'The text of a text file. Send this or token.' }.freeze
      TOKEN_PROPERTY   = { 'type' => 'string',
                           'description' => 'For any file, binary included: the token an upload to a create_upload URL ' \
                                            'answered with. Send this or content.' }.freeze

      private

      # Not attached yet, and validated, so a refusal names its cause before
      # anything is saved. A new record for content, the stored upload for a token.
      def pending_attachment(arguments)
        content = arguments['content']
        token   = arguments['token']
        raise InvalidArgument, 'Send content or token, not both' if content && token

        attachment = token ? uploaded_attachment(token, arguments['filename']) : text_attachment(content, arguments['filename'])
        raise ToolError, "Could not attach: #{attachment.errors.full_messages.join('; ')}" unless attachment.valid?

        attachment
      end

      def text_attachment(content, filename)
        if content.nil?
          raise InvalidArgument, 'Send content, the text of the file, or token, from an upload to a create_upload URL'
        end
        raise ToolError, 'content must not be empty' if content.empty?
        raise InvalidArgument, 'filename is required with content' if filename.blank?

        attachment = Attachment.new(file: content.b, author: user)
        attachment.filename     = filename.to_s
        attachment.content_type = Redmine::MimeType.of(attachment.filename) || 'text/plain'
        attachment
      end

      # Core's token, "id.digest", names a stored file no container holds yet.
      # Like core's REST API, it does not ask who uploaded it: the token is the proof.
      # A filename renames it, as core's attach by token does.
      def uploaded_attachment(token, filename)
        attachment = Attachment.find_by_token(token)
        raise ToolError, "No pending upload with token #{token.inspect}: it is unknown or already attached" if attachment.nil?

        if filename.present?
          attachment.filename     = filename.to_s
          attachment.content_type = Redmine::MimeType.of(attachment.filename) || attachment.content_type
        end
        attachment
      end
    end
  end
end
