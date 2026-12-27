# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "tmpdir"

# The two pages the gem builds itself (the search results and an archived
# version's page), requested through a real Rails app in a child process: both
# put their body into DocsUI::Shell as a block, and the Shell needs a view
# context. The body has to arrive in #docs-content on Phlex 2 and on Phlex 3,
# where a block passed to a component's .new is dropped without an error.
RSpec.describe "Full pages in a Rails app" do # rubocop:disable RSpec/DescribeClass
  # The response's "status", "html" and "content" (#docs-content's inner HTML).
  def get(path)
    Dir.mktmpdir("docs-kit-pages") do |root|
      FileUtils.mkdir_p(File.join(root, "app/views/layouts"))
      File.write(File.join(root, "app/views/layouts/application.html.erb"), "<html>HOST LAYOUT<%= yield %></html>")
      stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", script(root, path))
      raise "child process failed: #{stderr}" unless status.success?

      JSON.parse(stdout.lines.last)
    end
  end

  def script(root, path)
    <<~RUBY
      $LOAD_PATH.unshift #{File.expand_path('../../lib', __dir__).inspect}
      require "json"
      require "rails"
      require "action_controller/railtie"
      require "importmap-rails"
      require "phlex/rails"
      require "daisy_ui"
      require "docs_kit"

      class DocsKitPagesSpecApp < Rails::Application
        config.root = #{root.inspect}
        config.eager_load = false
        config.logger = Logger.new(nil)
        config.secret_key_base = "docs-kit-pages-spec"
        config.hosts.clear
      end

      DocsKitPagesSpecApp.initialize!

      class ArchivedController < ActionController::Base
        include DocsKit::Controller

        def show
          entry = Struct.new(:title, :markdown).new("Installation", "Add the **gem** first.")
          render_page(DocsUI::ArchivedPage.new(entry: entry))
        end
      end

      Rails.application.routes.draw do
        get "/docs/search" => "docs_kit/search#index"
        get "/archived" => "archived#show"
      end

      response = Rack::MockRequest.new(Rails.application).get(#{path.inspect})
      content = Nokogiri::HTML5(response.body).at_css("#docs-content")&.inner_html
      puts JSON.generate(status: response.status, html: response.body, content: content)
    RUBY
  end

  it "renders the search results inside the Shell's content column" do
    page = get("/docs/search?q=nothing")

    expect(page["status"]).to eq(200)
    expect(page["content"]).to include("No results for “nothing”.")
    # The Shell is the whole document: the host's layout wraps no part of it.
    expect(page["html"]).not_to include("HOST LAYOUT")
  end

  it "renders an archived version's page inside the Shell's content column" do
    page = get("/archived")

    expect(page["status"]).to eq(200)
    expect(page["content"]).to include("<h1").and include("<strong>gem</strong>")
    expect(page["html"]).not_to include("HOST LAYOUT")
  end
end
