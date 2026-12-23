# frozen_string_literal: true

require "json-schema"

JSON::Validator.use_multi_json = false

describe "Acceptance: apidoc.yml" do
  it "is valid" do
    document = YAML.load_file("config/apidoc.yml")
    schema = JSON.parse(File.read("spec/fixtures/openapi-schema-2024-10-18.json"))

    expect {
      JSON::Validator.validate!(schema, document)
    }.not_to raise_error
  end
end
