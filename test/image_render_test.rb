require "test_helper"

class ImageRenderTest < Sablon::TestCase
  def setup
    @template = Sablon.template(File.expand_path("fixtures/image_template.docx", __dir__))
    @first = picture(101)
    @second = picture(202)
    @second.rid = 42
    @sort_entries = Zip.sort_entries
  end

  def teardown
    Zip.sort_entries = @sort_entries
    super
  end

  def test_concurrent_renders_use_their_own_media
    # A has written its media. Finish B before A writes its relationships.
    interleave_before(Sablon::Processor::Image)

    assert_image render(@first), @first
  end

  def test_concurrent_renders_use_their_own_relationship_ids
    # A has written its relationships. B must not change the IDs used by A's drawing.
    interleave_before(Sablon::Processor::Document)

    assert_image render(@first), @first
  end

  def test_nested_render_restores_the_outer_image_ids
    before_processing(Sablon::Processor::Document) do
      assert_image render(@second), @second
    end

    assert_image render(@first), @first
  end

  def test_interleaved_fibers_on_one_thread
    first = Fiber.new { render(@first) }
    second = Fiber.new { render(@second) }
    before_processing(Sablon::Processor::Document) { Fiber.yield }
    first.resume
    before_processing(Sablon::Processor::Document) { Fiber.yield }
    second.resume

    assert_image first.resume, @first
    assert_image second.resume, @second
  end

  def test_failed_render_releases_its_image_ids
    before_processing(Sablon::Processor::Document) { raise "render failed" }
    assert_raises(RuntimeError) { render(@first) }

    assert_empty Sablon::Processor::Image.list_ids
    assert_image render(@second), @second
    assert_empty Sablon::Processor::Image.list_ids
  end

  def test_generated_ids_stay_off_the_input_image
    assert_image render(@first), @first
    assert_nil @first.rid
  end

  private

  def picture(id)
    Sablon::Image.create_by_path(File.expand_path("fixtures/images/r2-d2.png", __dir__), id)
  end

  def render(image)
    @template.render_to_string(items: [{ title: "Test", image: image }])
  end

  def interleave_before(target)
    before_processing(target) do
      other = Thread.new { render(@second) }
      assert other.join(10), "the second render must be able to finish independently"
      assert_image other.value, @second
    ensure
      other.kill.join if other && other.alive?
    end
  end

  # Run once, even when the callback re-enters the same template.
  def before_processing(target, &callback)
    @template.define_singleton_method(:process) do |processor, *args|
      if processor == target
        target = nil
        callback.call
      end
      super(processor, *args)
    end
  end

  def assert_image(bytes, image)
    Zip::File.open_buffer(bytes) do |zip|
      doc = Nokogiri::XML(zip.read("word/document.xml"))
      rels = Nokogiri::XML(zip.read("word/_rels/document.xml.rels"))
      expected_targets = ["media/image1.png", "media/#{image.name}"].sort
      image_rels = rels.xpath("//*[local-name()='Relationship' and @Type=$type]", {},
        "type" => Sablon::Processor::Image::IMAGE_TYPE)
      assert_equal expected_targets, image_rels.map { |r| r["Target"] }.sort
      assert_equal expected_targets.map { |t| "word/#{t}" }, zip.entries.map(&:name).grep(%r{^word/media/}).sort

      ids = doc.xpath("//a:blip/@r:embed", "a" => Sablon::Processor::Image::MAIN_NS_URI,
        "r" => "http://schemas.openxmlformats.org/officeDocument/2006/relationships").map(&:value)
      assert_equal 1, ids.size
      assert_equal "rId#{image.rid}", ids.first if image.rid
      matches = image_rels.select { |rel| rel["Id"] == ids.first }
      assert_equal ["media/#{image.name}"], matches.map { |rel| rel["Target"] }
      assert_equal image.data, zip.read("word/media/#{image.name}")
    end
  end
end
