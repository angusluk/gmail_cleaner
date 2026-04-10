require 'google/apis/gmail_v1'
require 'googleauth'
require 'googleauth/stores/file_token_store'
require 'webrick'
require 'json'

SCOPE = [
  'https://www.googleapis.com/auth/gmail.modify',
  'https://mail.google.com/'
]
CLIENT_SECRET_PATH = 'client_secret.json'
CREDENTIALS_PATH = 'token.json'
PORT = 8888

def start_oauth_server(authorizer)
  server = WEBrick::HTTPServer.new(Port: PORT, BindAddress: 'localhost')

  server.mount_proc('/oauth2callback') do |req, res|
    code = req.query['code']

    if code
      authorizer.get_and_store_credentials_from_code(code: code, user_id: 'default', base_url: "http://localhost:#{PORT}")
      res.body = '<html><body><h1>Authorization successful! Close this tab.</h1></body></html>'
      puts 'Credentials saved!'
      server.shutdown
    else
      res.status = 400
      res.body = '<html><body><h1>Error: No code received</h1></body></html>'
    end
  end

  server
end

def authorize
  client_id = Google::Auth::ClientId.from_file(CLIENT_SECRET_PATH)
  token_store = Google::Auth::Stores::FileTokenStore.new(file: CREDENTIALS_PATH)
  authorizer = Google::Auth::UserAuthorizer.new(client_id, SCOPE, token_store)

  credentials = authorizer.get_credentials('default')

  if credentials.nil?
    puts "Starting OAuth server on http://localhost:#{PORT}..."
    server = start_oauth_server(authorizer)
    Thread.new { server.start }
    sleep 1

    url = authorizer.get_authorization_url(base_url: "http://localhost:#{PORT}")
    puts "URL: #{url}"
    system("open '#{url}'")

    120.times do
      sleep 1
      if File.exist?(CREDENTIALS_PATH) && File.read(CREDENTIALS_PATH).length > 10
        puts 'Token file updated!'
        break
      end
    end

    credentials = authorizer.get_credentials('default')
    if credentials
      puts('Credentials loaded successfully!')
    else
      (puts 'Failed to get credentials'
       exit 1)
    end
  else
    puts 'Using cached credentials'
  end

  credentials
end

require 'date'

service = Google::Apis::GmailV1::GmailService.new
service.authorization = authorize

user_id = 'me'
six_months_ago = (Date.today << 6).strftime('%Y/%m/%d')
three_months_ago = (Date.today << 3).strftime('%Y/%m/%d')
ten_years_ago = (Date.today << 120).strftime('%Y/%m/%d')
BATCH_SIZE = 500

queries = [
  "category:forums before:#{three_months_ago}",
  "category:purchases before:#{six_months_ago}",
  "category:social before:#{three_months_ago}",
  "category:updates before:#{six_months_ago}",
  "category:promotions before:#{three_months_ago}",
  "before:#{ten_years_ago}"
]

begin
  total_deleted = 0

  queries.each do |query|
    puts "\nProcessing query: #{query}"
    page_token = nil
    query_deleted = 0

    loop do
      result = service.list_user_messages(user_id, q: query, page_token: page_token, max_results: BATCH_SIZE)
      break if result.messages.nil? || result.messages.empty?

      message_ids = result.messages.map(&:id)
      puts "Fetched #{message_ids.length} messages..."

      message_ids.each_slice(BATCH_SIZE) do |batch|
        puts "Deleting batch of #{batch.length} messages..."
        request = Google::Apis::GmailV1::BatchDeleteMessagesRequest.new(ids: batch)
        service.batch_delete_messages(user_id, request)
        query_deleted += batch.length
        total_deleted += batch.length
        puts "Batch complete. Query deleted: #{query_deleted}, Total deleted: #{total_deleted}"
      end

      page_token = result.next_page_token
      break unless page_token
    end

    puts "Query complete: #{query_deleted} messages deleted"
  end

  puts "\nCleanup complete. Total deleted: #{total_deleted}"
rescue StandardError => e
  puts "An error occurred: #{e.message}"
end
