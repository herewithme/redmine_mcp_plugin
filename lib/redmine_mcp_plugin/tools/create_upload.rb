# frozen_string_literal: true

module RedmineMcpPlugin
  module Tools
    class CreateUpload < Tool
      tool 'create_upload',
           title: 'Get a URL to upload a file',
           description: 'Get a one-time URL to upload a file of any type, binary included: PDF, image, office ' \
                        'document, archive. POST the raw bytes to it within 10 minutes with Content-Type: ' \
                        'application/octet-stream, e.g. curl -X POST -H "Content-Type: application/octet-stream" ' \
                        '--data-binary @report.pdf "<upload_url>". It answers with a token: pass it to ' \
                        'add_issue_attachment or add_file to attach the file.',
           # The permissions of the tools that attach the file, each of which
           # core grants with its own upload action.
           permission: %i[edit_issues edit_own_issues add_issue_notes manage_files],
           write: true,
           schema: {
             'type' => 'object',
             'properties' => {
               'filename' => { 'type' => 'string', 'description' => 'With extension, e.g. report.pdf.' }
             },
             'required' => %w[filename],
             'additionalProperties' => false
           }

      private

      def perform(arguments)
        filename = arguments['filename'].to_s.strip
        raise ToolError, 'filename must not be empty' if filename.empty?
        # Refused here rather than after the bytes are sent, which spends the URL.
        unless Attachment.valid_extension?(File.extname(filename))
          raise ToolError, "This Redmine does not accept files named #{filename.inspect}: see its allowed and denied extensions"
        end
        # The URL is built the way core builds the links of its emails, and
        # without the setting there is no address to give.
        if Setting.host_name.blank?
          raise ToolError, 'Upload URLs need the host name set under Administration > Settings > General'
        end

        {
          upload_url: absolute_url(:mcp_upload_url, UploadUrl.issue(user), filename: filename),
          method: 'POST',
          content_type: 'application/octet-stream',
          expires_in: UploadUrl::VALIDITY.to_i,
          max_size_kb: Setting.attachment_max_size.to_i,
          next: 'POST the file bytes to upload_url, then pass the token it answers with to add_issue_attachment or add_file.'
        }
      end
    end
  end
end
