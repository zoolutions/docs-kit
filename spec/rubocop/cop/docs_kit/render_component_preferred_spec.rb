# frozen_string_literal: true

require "docs_kit/rubocop"
require_relative "../../cop_spec_helper"

# The cop is proven in the consuming sites; these specs pin its contract so the
# gem copy never regresses. It enforces the Phlex-kit helper form
# (`DocsUI::Code(...)`) over `render DocsUI::Code.new(...)` for the DocsUI and
# DaisyUI kit modules, keeping the namespace prefix so the rewrite is safe in
# every rendering context.
RSpec.describe RuboCop::Cop::DocsKit::RenderComponentPreferred do
  include_context "with cop spec support"

  context "with a plain `render Kit::Class.new(...)`" do
    it "registers an offense and autocorrects to the kit helper form" do
      expect_offense(<<~RUBY)
        render DocsUI::Code.new(source, filename: "a.rb")
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Use `DocsUI::Code(source, filename: "a.rb")` instead of `render DocsUI::Code.new(source, filename: "a.rb")`.
      RUBY

      expect_correction(<<~RUBY)
        DocsUI::Code(source, filename: "a.rb")
      RUBY
    end
  end

  context "with a no-argument component" do
    it "keeps the empty-parens helper form" do
      expect_offense(<<~RUBY)
        render DocsUI::OnThisPage.new
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Use `DocsUI::OnThisPage()` instead of `render DocsUI::OnThisPage.new`.
      RUBY

      expect_correction(<<~RUBY)
        DocsUI::OnThisPage()
      RUBY
    end
  end

  context "with a brace block glued onto .new" do
    it "moves the block onto the helper call" do
      expect_offense(<<~RUBY)
        render DocsUI::Section.new("Title") { text "body" }
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Use `DocsUI::Section("Title")` instead of `render DocsUI::Section.new("Title")`.
      RUBY

      expect_correction(<<~RUBY)
        DocsUI::Section("Title") { text "body" }
      RUBY
    end
  end

  context "with a do...end block on the render call" do
    it "moves the block onto the helper call" do
      expect_offense(<<~RUBY)
        render DocsUI::Section.new("Title") do
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Use `DocsUI::Section("Title")` instead of `render DocsUI::Section.new("Title")`.
          text "body"
        end
      RUBY

      expect_correction(<<~RUBY)
        DocsUI::Section("Title") do
          text "body"
        end
      RUBY
    end
  end

  context "with the component in parentheses and the block on render" do
    # The form that keeps the block on Phlex 3, which drops one given to .new.
    it "drops both parentheses, keeping the block" do
      expect_offense(<<~RUBY)
        render(DocsUI::Section.new("Title")) { text "body" }
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Use `DocsUI::Section("Title")` instead of `render DocsUI::Section.new("Title")`.
      RUBY

      expect_correction(<<~RUBY)
        DocsUI::Section("Title") { text "body" }
      RUBY
    end

    it "drops a trailing comma with the closing parenthesis" do
      expect_offense(<<~RUBY)
        render(DocsUI::Code.new(source),)
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Use `DocsUI::Code(source)` instead of `render DocsUI::Code.new(source)`.
      RUBY

      expect_correction(<<~RUBY)
        DocsUI::Code(source)
      RUBY
    end

    it "drops both parentheses around a component with its own block" do
      expect_offense(<<~RUBY)
        render(DocsUI::Section.new("Title") { text "body" })
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Use `DocsUI::Section("Title")` instead of `render DocsUI::Section.new("Title")`.
      RUBY

      expect_correction(<<~RUBY)
        DocsUI::Section("Title") { text "body" }
      RUBY
    end
  end

  context "with a kit render nested inside another kit render's block" do
    # A very common Phlex idiom. Both offend; the outer correction must replace
    # only its own send (not the whole block, which spans the inner render), or
    # the two rewrites overlap and RuboCop raises a clobbering error.
    it "corrects both without overlapping rewrites" do
      expect_offense(<<~RUBY)
        render DocsUI::Section.new("Title") do
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Use `DocsUI::Section("Title")` instead of `render DocsUI::Section.new("Title")`.
          render DocsUI::Code.new(source)
          ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Use `DocsUI::Code(source)` instead of `render DocsUI::Code.new(source)`.
        end
      RUBY

      expect_correction(<<~RUBY)
        DocsUI::Section("Title") do
          DocsUI::Code(source)
        end
      RUBY
    end
  end

  context "when text sits between the arguments and the closing paren" do
    def autocorrect(source)
      autocorrect_source(source).tap { |corrected| expect(parse_source(corrected)).to be_valid_syntax }
    end

    it "keeps a heredoc body before a closing paren on its own line" do
      expect(autocorrect(<<~SOURCE)).to eq(<<~SOURCE)
        render(
          DocsUI::Code.new(<<~RUBY, lexer: :ruby)
            puts "sample, one"
          RUBY
        )
        after
      SOURCE
        DocsUI::Code(<<~RUBY, lexer: :ruby)
            puts "sample, one"
          RUBY
        after
      SOURCE
    end

    it "drops the trailing comma and keeps the heredoc body" do
      expect(autocorrect(<<~SOURCE)).to eq(<<~SOURCE)
        render(
          DocsUI::Code.new(<<~RUBY),
            puts "sample, one"
          RUBY
        )
        after
      SOURCE
        DocsUI::Code(<<~RUBY)
            puts "sample, one"
          RUBY
        after
      SOURCE
    end

    it "keeps a heredoc body inside the parens of new" do
      expect(autocorrect(<<~SOURCE)).to eq(<<~SOURCE)
        render DocsUI::Code.new(
          <<~RUBY
            puts "sample, one"
          RUBY
        )
        after
      SOURCE
        DocsUI::Code(
          <<~RUBY
            puts "sample, one"
          RUBY
        )
        after
      SOURCE
    end

    it "keeps a comment before the closing paren" do
      expect(autocorrect(<<~SOURCE)).to eq(<<~SOURCE)
        render(
          DocsUI::Code.new(source) # why, exactly
        )
        after
      SOURCE
        DocsUI::Code(source) # why, exactly
        after
      SOURCE
    end

    it "leaves a heredoc call with code after the closing paren alone" do
      expect(autocorrect(<<~SOURCE)).to eq(<<~SOURCE)
        render(
          DocsUI::Code.new(<<~RUBY)
            puts "sample, one"
          RUBY
        ) if shown
        after
      SOURCE
        render(
          DocsUI::Code.new(<<~RUBY)
            puts "sample, one"
          RUBY
        ) if shown
        after
      SOURCE
    end

    it "leaves a call with a comment before the component alone" do
      source = <<~SOURCE
        render( # keep me
          DocsUI::Code.new(source)
        )
      SOURCE

      expect(autocorrect(source)).to eq(source)
    end

    it "leaves a call with a comment before .new alone" do
      source = <<~SOURCE
        render DocsUI::Code
          # keep me
          .new(source)
      SOURCE

      expect(autocorrect(source)).to eq(source)
    end

    it "wraps arguments given to new without parens" do
      expect(autocorrect(<<~SOURCE)).to eq(<<~SOURCE)
        render DocsUI::Code.new source, lexer: :ruby
      SOURCE
        DocsUI::Code(source, lexer: :ruby)
      SOURCE
    end
  end

  context "with the DaisyUI kit module" do
    it "also fires (DaisyUI is a recognised kit)" do
      expect_offense(<<~RUBY)
        render DaisyUI::Button.new(:primary) { "Save" }
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Use `DaisyUI::Button(:primary)` instead of `render DaisyUI::Button.new(:primary)`.
      RUBY

      expect_correction(<<~RUBY)
        DaisyUI::Button(:primary) { "Save" }
      RUBY
    end
  end

  context "when the render target is not a recognised kit" do
    it "does not fire for a plain component" do
      expect_no_offenses(<<~RUBY)
        render SomeComponent.new(:x)
      RUBY
    end

    it "does not fire for an unqualified kit-looking constant" do
      # The cop requires the two-segment namespaced form (Kit::Class); a bare
      # constant may resolve to a different kit depending on inclusion order.
      expect_no_offenses(<<~RUBY)
        render Code.new(source)
      RUBY
    end
  end

  context "when the render argument is not a .new call" do
    it "ignores a class-method call like `render UI::Modal.clear`" do
      expect_no_offenses(<<~RUBY)
        render DocsUI::Modal.clear
      RUBY
    end
  end

  context "when the .new call is an element of an array literal" do
    it "ignores it (turbo_stream: [...] payloads are class-method calls, not instances)" do
      expect_no_offenses(<<~RUBY)
        render turbo_stream: [DocsUI::Code.new(source)]
      RUBY
    end
  end

  context "when render is given more than one argument" do
    it "does not fire (a single component instance is required)" do
      expect_no_offenses(<<~RUBY)
        render DocsUI::Code.new(source), layout: false
      RUBY
    end
  end
end
