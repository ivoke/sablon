module Sablon
  module Parser
    class MailMerge
      class MergeField
        KEY_PATTERN = /^\s*MERGEFIELD\s+([^ ]+)\s+\\\*\s+MERGEFORMAT\s*$/

        def valid?
          expression
        end

        def expression
          $1 if @raw_expression =~ KEY_PATTERN
        end

        private
        def replace_field_display(node, content)
          paragraph = node.ancestors(".//w:p").first
          display_node = get_display_node(node)
          content.append_to(paragraph, display_node)
          display_node.remove
        end

        def get_display_node(node)
          node.at_xpath(".//w:t", @namespaces)
        end
      end

      class ComplexField < MergeField
        def initialize(nodes, namespaces = nil)
          @nodes = nodes
          @namespaces = namespaces
          @raw_expression = @nodes.flat_map {|n| n.xpath(".//w:instrText", @namespaces).map(&:content) }.join
        end

        def valid?
          separate_node && get_display_node(pattern_node) && expression
        end

        def replace(content)
          replace_field_display(pattern_node, content)
          (@nodes - [pattern_node]).each(&:remove)
        end

        def remove
          @nodes.each(&:remove)
        end

        def ancestors(*args)
          @nodes.first.ancestors(*args)
        end

        def start_node
          @nodes.first
        end

        def end_node
          @nodes.last
        end

        private
        def pattern_node
          separate_node.next_element
        end

        def separate_node
          @nodes.detect {|n| n.at_xpath(".//w:fldChar[@w:fldCharType='separate']", @namespaces) }
        end
      end

      class SimpleField < MergeField
        def initialize(node)
          @node = node
          @raw_expression = @node["w:instr"]
        end

        def replace(content)
          remove_extra_runs!
          replace_field_display(@node, content)
          @node.replace(@node.children)
        end

        def remove
          @node.remove
        end

        def ancestors(*args)
          @node.ancestors(*args)
        end

        def start_node
          @node
        end
        alias_method :end_node, :start_node

        private
        def remove_extra_runs!
          @node.search(".//w:r")[1..-1].each(&:remove)
        end
      end

      def parse_fields(xml)
        fields = []
        xml.traverse do |node|
          if node.name == "fldSimple"
            field = SimpleField.new(node)
          elsif node.name == "fldChar" && node["w:fldCharType"] == "begin"
            field = build_complex_field(node)
          end
          fields << field if field && field.valid?
        end
        fields
      end

      private
      def build_complex_field(node)
        # These queries only use w. Avoid registering every namespace on every
        # run, and let Nokogiri resolve the bindings for other root prefixes.
        root = node.document.root
        word = root && root.namespace
        namespaces = { "w" => word.href } if word && word.prefix == "w"

        possible_field_node = node.parent
        field_nodes = [possible_field_node]
        while possible_field_node && !possible_field_node.at_xpath(".//w:fldChar[@w:fldCharType='end']", namespaces)
          possible_field_node = possible_field_node.next_element
          field_nodes << possible_field_node
        end
        ComplexField.new(field_nodes, namespaces)
      end
    end
  end
end
