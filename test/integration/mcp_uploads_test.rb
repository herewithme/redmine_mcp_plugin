# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# A file that is not text, end to end: create_upload, a POST of the bytes to
# the URL it returns, then a tool that attaches the stored file by its token.
class McpUploadsTest < Redmine::IntegrationTest
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :issues, :issue_statuses, :trackers, :enumerations, :enabled_modules,
           :projects_trackers, :workflows, :versions, :journals, :journal_details

  # Every byte value, so an encoding step on the way would show.
  BYTES = "%PDF-1.7\n".b + (0..255).map(&:chr).join.b + "\x00\xFF\r\n%%EOF".b

  def setup
    set_tmp_attachments_directory
    Setting.rest_api_enabled = '1'
    enable(read_only: '0')
    User.current = nil
  end

  def teardown
    Setting.clear_cache
    User.current = nil
  end

  def enable(read_only:)
    Setting.plugin_redmine_mcp_plugin =
      RedmineMcpPlugin::Settings::DEFAULTS.merge('enabled' => '1', 'read_only' => read_only)
    Setting.clear_cache
  end

  def call_tool(name, arguments, user: User.find(2))
    post_mcp({ jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: name, arguments: arguments } },
             { 'X-Redmine-API-Key' => user.api_key })
    JSON.parse(response.body)['result']
  end

  def state(result)
    assert_not result['isError'], result.inspect
    result['structuredContent']
  end

  def refusal(result)
    assert result['isError'], result.inspect
    result['content'].first['text']
  end

  def upload_url(filename = 'report.pdf')
    state(call_tool('create_upload', { 'filename' => filename }))['upload_url']
  end

  # The path and query of the URL, which the integration session posts to.
  def upload(url, bytes = BYTES, headers = {})
    post url.sub(%r{\Ahttps?://[^/]+}, ''), params: bytes, headers: { 'CONTENT_TYPE' => 'application/octet-stream' }.merge(headers)
    JSON.parse(response.body)
  end

  def uploaded_token(filename = 'report.pdf')
    reply = upload(upload_url(filename))
    assert_response :created
    reply['token']
  end

  # --- the whole path ---------------------------------------------------------------------

  def test_create_upload_answers_a_one_time_url
    reply = state(call_tool('create_upload', { 'filename' => 'report.pdf' }))

    assert_match %r{\Ahttp://localhost:3000/mcp/uploads/[0-9a-f]{40}\?filename=report\.pdf\z}, reply['upload_url']
    assert_equal 'POST', reply['method']
    assert_equal 'application/octet-stream', reply['content_type']
    assert_equal 600, reply['expires_in']
    assert_equal 1, Token.where(user_id: 2, action: 'mcp_upload').count
  end

  def test_a_binary_file_is_attached_to_an_issue_byte_for_byte
    url   = upload_url
    reply = upload(url)
    assert_response :created
    assert_equal 'report.pdf', reply['filename']
    assert_equal BYTES.bytesize, reply['filesize']
    assert_equal 'application/pdf', reply['content_type']

    journals = Issue.find(1).journals.count
    added = state(call_tool('add_issue_attachment', { 'issue' => 1, 'token' => reply['token'], 'description' => 'Signed' }))
    attachment = Attachment.find(added['id'])

    assert_equal Issue.find(1), attachment.container
    assert_equal User.find(2), attachment.author
    assert_equal 'Signed', added['description']
    assert_equal 'application/pdf', added['content_type']
    assert_equal BYTES, File.binread(attachment.diskfile)
    assert_equal journals + 1, Issue.find(1).journals.count
  end

  def test_a_binary_file_is_added_to_the_files_module_and_renamed
    token = uploaded_token('draft.bin')
    added = state(call_tool('add_file', { 'project' => 'ecookbook', 'token' => token, 'filename' => 'final.pdf', 'version' => 2 }))

    attachment = Attachment.find(added['id'])
    assert_equal Version.find(2), attachment.container
    assert_equal 'final.pdf', attachment.filename
    assert_equal 'application/pdf', attachment.content_type
    assert_equal BYTES, File.binread(attachment.diskfile)
  end

  # --- the URL ----------------------------------------------------------------------------

  def test_the_url_takes_one_file_only
    url = upload_url
    assert_difference 'Attachment.count', 1 do
      upload(url)
      assert_response :created
      assert_match 'already used', upload(url)['error']
      assert_response :not_found
    end
  end

  def test_an_expired_or_unknown_url_is_refused
    url = upload_url
    travel 11.minutes do
      assert_no_difference 'Attachment.count' do
        assert_match 'expired', upload(url)['error']
        assert_response :not_found
      end
    end
    assert_equal 0, Token.where(action: 'mcp_upload').count

    upload('/mcp/uploads/0123456789abcdef0123456789abcdef01234567')
    assert_response :not_found
    upload('/mcp/uploads/not-hex')
    assert_response :not_found
  end

  # Refused before the URL is spent, so the same URL works once the request is right.
  def test_a_wrong_content_type_or_an_empty_body_leaves_the_url_usable
    url = upload_url
    assert_match 'application/octet-stream', upload(url, BYTES, 'CONTENT_TYPE' => 'application/pdf')['error']
    assert_response :not_acceptable
    assert_match 'empty', upload(url, '')['error']
    assert_equal 422, response.status

    upload(url)
    assert_response :created
  end

  # Core's own checks, made when the file is stored. The URL is spent then.
  def test_the_size_limit_and_the_extension_lists_apply
    with_settings attachment_max_size: '1' do
      url = upload_url
      assert_match 'This URL is now used', upload(url, 'x' * 2048)['error']
      assert_equal 422, response.status
      upload(url, 'x')
      assert_response :not_found
    end

    with_settings attachment_extensions_denied: 'exe' do
      assert_match 'does not accept files named "setup.exe"', refusal(call_tool('create_upload', { 'filename' => 'setup.exe' }))
      url = upload_url('notes.txt').sub('notes.txt', 'setup.exe')
      upload(url)
      assert_equal 422, response.status

      token = uploaded_token('notes.txt')
      assert_match 'Could not attach', refusal(call_tool('add_issue_attachment', { 'issue' => 1, 'token' => token, 'filename' => 'setup.exe' }))
      assert_nil Attachment.find_by_token(token).container
    end
  end

  def test_the_url_is_refused_when_the_endpoint_is_off_read_only_or_its_user_locked
    url = upload_url

    enable(read_only: '1')
    assert_match 'read-only', upload(url)['error']
    assert_response :forbidden

    Setting.plugin_redmine_mcp_plugin = RedmineMcpPlugin::Settings::DEFAULTS.merge('enabled' => '0')
    Setting.clear_cache
    upload(url)
    assert_response :forbidden

    enable(read_only: '0')
    upload(url, BYTES, 'Origin' => 'https://evil.example')
    assert_response :forbidden

    User.find(2).lock!
    assert_no_difference 'Attachment.count' do
      upload(url)
      assert_response :not_found
    end
  end

  def test_create_upload_needs_the_host_name
    with_settings host_name: '' do
      assert_match 'host name', refusal(call_tool('create_upload', { 'filename' => 'report.pdf' }))
    end
    assert_equal 0, Token.where(action: 'mcp_upload').count
  end

  # --- the tools' arguments ---------------------------------------------------------------

  def test_the_tools_take_content_or_token
    token = uploaded_token
    assert_match 'not both', refusal(call_tool('add_issue_attachment', { 'issue' => 1, 'token' => token, 'content' => 'x' }))
    assert_match 'Send content', refusal(call_tool('add_file', { 'project' => 'ecookbook' }))
    assert_match 'filename is required with content', refusal(call_tool('add_issue_attachment', { 'issue' => 1, 'content' => 'x' }))
    assert_match 'content must not be empty', refusal(call_tool('add_file', { 'project' => 'ecookbook', 'filename' => 'a.txt', 'content' => '' }))
    assert_match 'No pending upload', refusal(call_tool('add_issue_attachment', { 'issue' => 1, 'token' => '1.abc' }))

    state(call_tool('add_issue_attachment', { 'issue' => 1, 'token' => token }))
    assert_match 'No pending upload', refusal(call_tool('add_file', { 'project' => 'ecookbook', 'token' => token }))
  end

  def test_create_upload_follows_the_permissions_of_the_attaching_tools
    assert_includes tool_names(User.find(2)), 'create_upload'
    enable(read_only: '1')
    assert_not_includes tool_names(User.find(2)), 'create_upload'
    enable(read_only: '0')

    Role.find_each { |role| role.remove_permission!(:edit_issues, :edit_own_issues, :add_issue_notes, :manage_files) }
    assert_not_includes tool_names(User.find(2)), 'create_upload'
    call_tool('create_upload', { 'filename' => 'a.pdf' })
    # The dispatcher names a tool the caller may not use as it names one that does not exist.
    assert_equal 'Unknown tool: create_upload', JSON.parse(response.body)['error']['message']
    assert_equal 0, Token.where(action: 'mcp_upload').count
  end

  def test_an_oauth_token_lists_create_upload_with_one_of_the_four_scopes
    client = Doorkeeper::Application.create!(name: 'MCP client', redirect_uri: 'http://127.0.0.1:4567/callback',
                                             scopes: 'view_project view_issues add_issue_notes manage_files')
    with_scopes = ->(scopes) { tool_names(nil, bearer(client, scopes)) }

    assert_includes with_scopes.call('view_project manage_files'), 'create_upload'
    assert_includes with_scopes.call('view_project view_issues add_issue_notes'), 'create_upload'
    assert_not_includes with_scopes.call('view_project view_issues'), 'create_upload'
  end

  private

  def bearer(client, scopes)
    token = Doorkeeper::AccessToken.create!(application_id: client.id, resource_owner_id: 2, scopes: scopes, expires_in: 3600)
    { 'Authorization' => "Bearer #{token.respond_to?(:plaintext_token) && token.plaintext_token || token.token}" }
  end

  def tool_names(user, headers = nil)
    post_mcp({ jsonrpc: '2.0', id: 1, method: 'tools/list' }, headers || { 'X-Redmine-API-Key' => user.api_key })
    JSON.parse(response.body)['result']['tools'].map { |tool| tool['name'] }
  end

  def post_mcp(message, credentials)
    post '/mcp', params: message.to_json,
                 headers: credentials.merge('CONTENT_TYPE' => 'application/json', 'Accept' => 'application/json, text/event-stream')
  end
end
