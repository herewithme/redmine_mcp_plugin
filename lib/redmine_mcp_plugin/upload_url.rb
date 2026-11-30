# frozen_string_literal: true

module RedmineMcpPlugin
  # One-time URLs that take a file's bytes, for the files a tool argument
  # cannot carry: a model writes text, and a PDF or an image is not text.
  #
  # Kept in core's tokens table, so the plugin needs no migration of its own:
  # a random value tied to a user, purged with the other expired tokens by
  # Token.destroy_expired. The URL is a capability. Whoever holds it may store
  # one file as that user, within VALIDITY, once, and nothing more: the file
  # stays unattached until a tool attaches it under the caller's permissions
  # and scopes, as core's REST upload does.
  module UploadUrl
    ACTION      = 'mcp_upload'
    VALIDITY    = 10.minutes
    # Core deletes the oldest when a user asks for one more.
    MAX_PENDING = 10

    module_function

    # Run by init.rb on every code reload, since Token keeps its actions in a
    # class variable. A Proc, because core calls the validity when it responds to call.
    def register
      Token.add_action ACTION, max_instances: MAX_PENDING, validity_time: proc { VALIDITY }
    end

    def issue(user)
      Token.create!(user: user, action: ACTION).value
    end

    # The user the URL was issued to, or nil when it is unknown, expired or
    # used. Used means deleted: the one request whose delete removes the row
    # wins, so two uploads racing on the same URL cannot both store a file.
    def consume(value)
      token = Token.find_token(ACTION, value)
      return nil if token.nil?
      return nil unless Token.where(id: token.id).delete_all == 1
      return nil if token.created_on <= VALIDITY.ago

      token.user
    end
  end
end
