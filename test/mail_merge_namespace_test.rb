require "test_helper"
require "support/document_xml_helper"
require "tempfile"

class MailMergeNamespaceTest < Sablon::TestCase
  include DocumentXMLHelper

  def test_split_fields_do_not_collect_all_namespaces_for_every_run
    xml = wrap("<w:p>#{field('=net')}#{field('=tax')}</w:p>")
    original = xml.root.method(:namespaces)
    calls = 0
    collect = lambda do
      calls += 1
      original.call
    end

    xml.root.stub(:namespaces, collect) do
      fields = Sablon::Parser::MailMerge.new.parse_fields(xml)
      assert_equal %w[=net =tax], fields.map(&:expression)
    end
    assert_operator calls, :<=, 1
  end

  def test_each_document_uses_its_own_word_binding_and_display_run
    body = field("=net").sub("<w:t>", "<x:t>other</x:t><w:t>")
    [WORD, STRICT, WORD].each do |uri|
      xml = Nokogiri::XML(part("document", "<w:p>#{body}</w:p>", uri))
      Sablon::Processor::Document.process(xml, net: "42.50")
      assert_equal ["42.50"], xml.xpath("//w:r[w:rPr/w:b]/w:t").map(&:text)
      assert_equal ["other"], xml.xpath("//w:t", "w" => "urn:other").map(&:text)
    end
  end

  def test_word_prefix_is_available_when_the_root_uses_another_prefix
    xml = Nokogiri::XML(%(<x:root xmlns:x="urn:other" xmlns:w="#{WORD}">
      <w:p>#{field('=net')}</w:p>
    </x:root>))
    assert_equal ["=net"], Sablon::Parser::MailMerge.new.parse_fields(xml).map(&:expression)
  end

  def test_building_a_complex_field_from_nodes_alone_keeps_implicit_lookup
    xml = wrap("<w:p>#{field('=net')}</w:p>")
    merge = Sablon::Parser::MailMerge::ComplexField.new(xml.xpath("//w:r").to_a)
    assert merge.valid?
    assert_equal "=net", merge.expression
  end

  def test_incomplete_fields_do_not_hide_the_next_field
    no_text = field("=missing").sub("<w:t>placeholder</w:t>", "")
    no_separator = field("=hidden").sub('<w:fldChar w:fldCharType="separate"/>', "")
    xml = wrap("<w:p>#{no_text}#{no_separator}#{field('=net')}</w:p>")
    assert_equal ["=net"], Sablon::Parser::MailMerge.new.parse_fields(xml).map(&:expression)
  end

  def test_nested_and_simple_fields_in_repeated_renders_with_headers_and_footers
    sort_entries = Zip.sort_entries
    body = <<-XML
      <w:body>
        <w:p>#{field('items:each(item)')}</w:p>
        <w:p>#{field('item.visible:if')}</w:p>
        <w:p>#{field('=item.price')}</w:p>
        <w:p>#{field('item.visible:endIf')}</w:p>
        <w:p>#{field('items:endEach')}</w:p>
        <w:p><w:fldSimple w:instr=" MERGEFIELD =total \\* MERGEFORMAT "><w:r><w:t>total</w:t></w:r></w:fldSimple></w:p>
      </w:body>
    XML
    items = [{ visible: true, price: "12.50" }, { visible: false, price: "9.00" }, { visible: true, price: "1.50" }]

    Tempfile.create(["fields", ".docx"]) do |file|
      Zip::OutputStream.open(file.path) do |zip|
        zip.put_next_entry("word/document.xml")
        zip.write(part("document", body))
        zip.put_next_entry("word/header1.xml")
        zip.write(part("hdr", "<w:p>#{field('=title')}</w:p>"))
        zip.put_next_entry("word/footer1.xml")
        zip.write(part("ftr", "<w:p>#{field('=total')}</w:p>"))
      end
      template = Sablon.template(file.path)

      assert_equal [%w[12.50 1.50 14.00], ["Bill"], ["14.00"]],
        rendered_text(template, title: "Bill", items: items, total: "14.00")
      assert_equal [["0.00"], ["Empty"], ["0.00"]],
        rendered_text(template, title: "Empty", items: [], total: "0.00")
    end
  ensure
    Zip.sort_entries = sort_entries
  end

  private
  WORD = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
  STRICT = "http://purl.oclc.org/ooxml/wordprocessingml/main"

  def field(expression)
    <<-XML
      <w:r><w:fldChar w:fldCharType="begin"/></w:r>
      <w:r><w:instrText> MERGE</w:instrText></w:r>
      <w:r><w:instrText>FIELD #{expression} \\* MERGEFORMAT </w:instrText></w:r>
      <w:r><w:fldChar w:fldCharType="separate"/></w:r>
      <w:r><w:rPr><w:b/></w:rPr><w:t>placeholder</w:t></w:r>
      <w:r><w:fldChar w:fldCharType="end"/></w:r>
    XML
  end

  def part(name, body, uri = WORD)
    %(<w:#{name} xmlns:w="#{uri}" xmlns:x="urn:other">#{body}</w:#{name}>)
  end

  def rendered_text(template, context)
    Zip::File.open_buffer(template.render_to_string(context)) do |zip|
      return %w[document header1 footer1].map do |name|
        Nokogiri::XML(zip.read("word/#{name}.xml")).xpath("//w:t").map(&:text)
      end
    end
  end
end
