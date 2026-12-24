# frozen_string_literal: true

if /^true$/i.match?(ENV.fetch("COVERAGE", nil))
  require "simplecov"
  SimpleCov.start do
    enable_coverage :branch
    cover "lib/**/*.{rb,rake}"
    group "Controllers", "lib/controller"
    group "Use cases", "lib/use_case"
    group "Gateways", "lib/gateway"
    group "Helpers", "lib/helper"
  end
end

ENV["RACK_ENV"] = "test"
ENV["APP_ENV"] = "test"
ENV["RAILS_ENV"] = "test"
ENV["STAGE"] = "test"
ENV["DATABASE_URL"] ||= "postgresql://postgres:postgres@127.0.0.1/auth_test"
ENV["JWT_SECRET"] = "TestingSecretString"
ENV["JWT_ISSUER"] = "test.auth"
ENV["EPB_UNLEASH_URI"] = "https://test-toggle-server/api"
ENV["FAKER_LAZY_LOAD"] = "1"

require "epb-auth-tools"
require "faker"
require "rack/test"
require "rake"
require "rspec"
require "active_support"
require "active_support/core_ext"
require "sinatra/activerecord"
require "sinatra/activerecord/rake"
require "timecop"
require "uuid"
require "zeitwerk"

class TestLoader
  def self.setup
    @loader = Zeitwerk::Loader.new
    @loader.push_dir("#{__dir__}/../lib/")
    @loader.push_dir("#{__dir__}/../spec/test_doubles/")
    @loader.inflector.inflect "oauth_token_controller" => "OAuthTokenController"
    @loader.inflector.inflect "oauth_token_test_controller" => "OAuthTokenTestController"
    @loader.setup
  end

  def self.override(path)
    load path
  end
end

TestLoader.setup

def loader_enable_override(name)
  TestLoader.override "overrides/#{name}.rb"
end

def loader_enable_original(lib_name)
  TestLoader.override "#{__dir__}/../lib/#{lib_name}.rb"
end

loader_enable_override "helper/toggles"

module RSpecMixin
  def app
    Service
  end

  def container
    Container.new
  end

  def create_user(name: nil, email: nil, password: nil)
    name = Faker::Name.unique.name if name.nil?
    email = Faker::Internet.unique.email if email.nil?
    password = Faker::Alphanumeric.alpha number: 16 if password.nil?

    Gateway::UserGateway.new.create email:,
                                    name:,
                                    password:
  end

  def create_client(name: nil, supplemental: {}, scopes: [])
    if name.nil?
      name = Faker::Company.name
    end

    Gateway::ClientGateway.new.create name:,
                                      scopes:,
                                      supplemental:
  end

  def client_token(client)
    create_token id: client.id,
                 scopes: client.scopes,
                 supplemental: client.supplemental
  end

  def create_token(id: nil, scopes: [], supplemental: {})
    Auth::Token.new iss: ENV["JWT_ISSUER"],
                    sub: id,
                    iat: Time.now.to_i,
                    exp: Time.now.to_i + (60 * 60),
                    scopes:,
                    supplemental:
  end

  def request_token(client_id, client_secret)
    header "Authorization", "Basic #{Base64.encode64([client_id, client_secret].join(':'))}"
    response = post "/oauth/token"

    MockedResponse.new body: JSON.parse(response.body, symbolize_names: true),
                       status: response.status,
                       content_type: response.content_type
  end

  def make_request(token = nil)
    if token
      header "Authorization", "Bearer #{token.encode(ENV['JWT_SECRET'])}"
    end

    response = yield

    MockedResponse.new body: JSON.parse(response.body, symbolize_names: true),
                       status: response.status,
                       content_type: response.content_type
  end

  def find_client_secret(client_id, secret)
    sql = "SELECT *
         FROM client_secrets
         WHERE client_id = $1 AND secret = crypt($2, secret)"

    binds = [
      ActiveRecord::Relation::QueryAttribute.new(
        "client_id",
        client_id,
        ActiveRecord::Type::String.new,
      ),
      ActiveRecord::Relation::QueryAttribute.new(
        "secret",
        secret,
        ActiveRecord::Type::String.new,
      ),
    ]
    ActiveRecord::Base.connection.exec_query(sql, "SQL", binds)
  end

  class MockedResponse
    attr_reader :body, :status, :content_type

    def initialize(body:, status:, content_type:)
      @body = body
      @status = status
      @content_type = content_type
    end

    def get(path)
      @body.dig(*path)
    end
  end
end

RSpec.configure do |config|
  config.include RSpecMixin
  config.include Rack::Test::Methods
  config.order = :random
  config.default_formatter = "doc" if config.files_to_run.one?
end

RSpec::Matchers.define :be_a_valid_jwt_token do
  match do |actual|
    processor = Auth::TokenProcessor.new ENV["JWT_SECRET"], ENV["JWT_ISSUER"]
    _token = processor.process actual
    true
  rescue StandardError
    false
  end
end

RSpec::Matchers.define :be_a_valid_uuid do
  match { |actual| !UUID.validate(actual).nil? }
end

RSpec.shared_context "with a server" do |**env|
  let(:server_url) { "http://localhost:9393" }

  process_id = nil

  before(:all) do
    process = IO.popen([env, "rackup", "-q", "-o", "127.0.0.1", "-p", "9393", { err: %i[child out] }])
    process_id = process.pid
    output = ""
    loop do
      line = process.readline
      break if line.include?("Listening on http://127.0.0.1:9393")

      output += line
    end
  rescue EOFError
    raise "test server failed to start: #{output}"
  end

  after(:all) do
    if process_id
      Process.kill("INT", process_id)
      Process.wait(process_id)
    end
  end
end
