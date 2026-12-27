# frozen_string_literal: true

module RuboCop
  module Cop
    module DocsKit
      # Enforces the kit helper form over `render <Kit>::<Class>.new(...)`.
      #
      # The docs-kit `DocsUI` module and the `DaisyUI` gem are both extended with
      # `Phlex::Kit`, which defines a singleton method per component class. That
      # makes `DocsUI::Code(...)` equivalent to `render DocsUI::Code.new(...)` but
      # terser and consistent. Adapted from cosmos' Cosmos/RenderComponentPreferred.
      #
      # @example
      #   # bad
      #   render DocsUI::Code.new(source, filename: "a.rb")
      #   render DocsUI::Section.new("Title") { ... }
      #   render DaisyUI::Button.new(:primary) { "Save" }
      #   render(DocsUI::Prose.new) { ... }
      #
      #   # good
      #   DocsUI::Code(source, filename: "a.rb")
      #   DocsUI::Section("Title") { ... }
      #   DaisyUI::Button(:primary) { "Save" }
      #   DocsUI::Prose() { ... }
      #
      # The cop keeps the namespace prefix (`DocsUI::Code(...)` rather than
      # `Code(...)`) because the unqualified helper may resolve to a different kit
      # depending on inclusion order. Keeping the prefix makes the rewrite
      # mechanically safe in every rendering context.
      #
      # Contexts the cop does NOT fire in:
      # - `render <class-method-call>` like `render UI::Modal.clear` — not a .new.
      # - elements of a `turbo_stream: [...]` array — class-method calls that
      #   return Turbo Stream payloads, not `.new` component instances.
      class RenderComponentPreferred < Base
        extend AutoCorrector

        MSG = "Use `%<suggestion>s` instead of `%<original>s`."

        # Kit modules recognised by the cop.
        KIT_MODULES = %w[
          DocsUI
          DaisyUI
        ].to_set.freeze

        # `render Kit::Class.new(args)` — plain send.
        def_node_matcher :render_new_send, <<~PATTERN
          (send nil? :render $(send $const :new ...))
        PATTERN

        # `render Kit::Class.new(args) { ... }` — brace block glued onto .new.
        def_node_matcher :render_new_block, <<~PATTERN
          (send nil? :render (block $(send $const :new ...) _ _))
        PATTERN

        def on_send(node)
          return if inside_array_literal?(node)
          return unless node.arguments.length == 1

          match = render_new_send(node) || render_new_block(node)
          return unless match

          new_call_node, const_node = match

          namespace = kit_namespace(const_node)
          return unless namespace

          helper_headline = helper_headline(new_call_node, const_node)
          original_headline = "render #{new_call_node.source}"

          add_offense(node, message: format(MSG, suggestion: helper_headline, original: original_headline)) do |corrector|
            rewrite(corrector, node, new_call_node, const_node)
          end
        end

        private

        # Touches only the tokens that change (`render(`, `.new`, the closing
        # paren), never the text between them: a heredoc body or a comment can
        # sit there, and so can a nested kit render that corrects on its own.
        def rewrite(corrector, node, new_call_node, const_node)
          closing = node.parenthesized? ? closing_ranges(node) : []
          return unless closing && only_whitespace_removed?(node, new_call_node, const_node)

          corrector.remove(node.source_range.begin.join(const_node.source_range.begin))
          rewrite_new(corrector, new_call_node)
          closing.each { |range| corrector.remove(range) }
        end

        # A comment before the constant or around `.new` would go with the tokens
        # beside it, so such a call is reported and left for a person to rewrite.
        def only_whitespace_removed?(node, new_call_node, const_node)
          opening = node.parenthesized? ? node.loc.begin : node.loc.selector
          dot = new_call_node.loc.dot
          [opening.end.join(const_node.source_range.begin),
           const_node.source_range.end.join(dot.begin),
           dot.end.join(new_call_node.loc.selector.begin)].all? { |range| range.source.match?(/\A[\s\\]*\z/) }
        end

        # `.new(args)` keeps its parens; `.new args` and a bare `.new` get some.
        def rewrite_new(corrector, new_call_node)
          dot_new = new_call_node.receiver.source_range.end.join(new_call_node.loc.selector)
          return corrector.remove(dot_new) if new_call_node.parenthesized?
          return corrector.replace(dot_new, "()") if new_call_node.arguments.empty?

          corrector.replace(dot_new.begin.join(new_call_node.first_argument.source_range.begin), "(")
          corrector.insert_after(new_call_node.last_argument.source_range, ")")
        end

        # What goes with the opening paren of `render(...)`: the closing one and
        # a trailing comma. Nil when that can't be done without breaking a
        # heredoc terminator or a comment, because code follows the paren.
        def closing_ranges(node)
          argument_end = node.first_argument.source_range.end
          between = argument_end.join(node.loc.end.begin)
          return [between.join(node.loc.end)] if between.source.match?(/\A\s*,?\s*\z/)

          buffer = between.source_buffer
          return unless buffer.source[node.loc.end.end_pos..].match?(/\A[ \t]*$/)

          comma = between.source[/\A[ \t]*,/]
          indent = between.source[/\s*\z/]
          ranges = [node.loc.end.adjust(begin_pos: -indent.length)]
          ranges << argument_end.resize(comma.length) if comma
          ranges
        end

        def inside_array_literal?(node)
          node.parent&.array_type?
        end

        def kit_namespace(const_node)
          segments = const_segments(const_node)
          return nil if segments.nil? || segments.length < 2

          KIT_MODULES.include?(segments.first) ? segments.first : nil
        end

        def const_segments(node)
          parts = []
          cur = node
          while cur&.const_type?
            parts.unshift(cur.short_name.to_s)
            cur = cur.children.first
          end
          parts
        end

        # `DocsUI::Code(args)` — the helper form the render becomes. This is both
        # the offense-message suggestion and the exact replacement text (the block,
        # if any, is preserved separately by keeping the rewrite range off it).
        def helper_headline(new_call_node, const_node)
          args_source = call_args_source(new_call_node)
          prefix = const_node.source
          args_source.empty? ? "#{prefix}()" : "#{prefix}(#{args_source})"
        end

        def call_args_source(new_call_node)
          return "" if new_call_node.arguments.empty?

          first = new_call_node.arguments.first
          last = new_call_node.arguments.last
          first_pos = first.source_range.begin_pos
          last_pos = last.source_range.end_pos
          new_call_node.source_range.source_buffer.source[first_pos...last_pos]
        end
      end
    end
  end
end
