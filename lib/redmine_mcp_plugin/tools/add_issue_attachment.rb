# frozen_string_literal: true

module RedmineMcpPlugin
  module Tools
    class AddIssueAttachment < Tool
      include Attachments

      tool 'add_issue_attachment',
           title: 'Attach a file to an issue',
           description: 'Attach a file to an issue: a text file through content, any file, binary included, through ' \
                        'the token of an upload to a create_upload URL. Notifies watchers as an issue update. End with the url.',
           permission: %i[edit_issues edit_own_issues add_issue_notes],
           plain: %w[description],
           write: true,
           schema: {
             'type' => 'object',
             'properties' => {
               'issue' => { 'type' => 'integer', 'description' => 'Issue id.' },
               'filename' => { 'type' => 'string',
                               'description' => 'With extension, e.g. report.md. Required with content; with token, renames the upload.' },
               'content' => Attachments::CONTENT_PROPERTY,
               'token' => Attachments::TOKEN_PROPERTY,
               'description' => { 'type' => 'string' }
             },
             'required' => %w[issue],
             'additionalProperties' => false
           }

      private

      def perform(arguments)
        issue = fetch_issue(arguments['issue'])
        authorize_attachment!(issue)
        attachment = pending_attachment(arguments)

        # Core's upload path: the file first, then the issue takes it by token.
        # save_attachments sets the description from the token hash, so it goes there.
        issue.init_journal(user)
        Issue.transaction do
          attachment.save!
          issue.save_attachments([{ 'token' => attachment.token, 'description' => arguments['description'].to_s }])
          raise ToolError, "Could not attach: #{issue.errors.full_messages.join('; ')}" unless issue.save
        end

        attachment_row(attachment.reload).merge(issue_id: issue.id, journal_id: issue.current_journal&.id,
                                                issue_url: absolute_url(:issue_url, issue))
      end

      # Core's rule is attributes_editable? or notes_addable?, per tracker; the
      # scope-aware allowed_to? on the same three permissions comes first.
      def authorize_attachment!(issue)
        scoped = user.allowed_to?(:edit_issues, issue.project) ||
                 (issue.author_id == user.id && user.allowed_to?(:edit_own_issues, issue.project)) ||
                 user.allowed_to?(:add_issue_notes, issue.project)
        raise ToolError, 'You do not have permission to do that' unless scoped && issue.attachments_addable?(user)
      end
    end
  end
end
