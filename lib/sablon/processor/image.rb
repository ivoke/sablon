# The code of that class was inspired in "kubido Fork - https://github.com/kubido/"

module Sablon
  module Processor
    class Image
      PICTURE_NS_URI = 'http://schemas.openxmlformats.org/drawingml/2006/picture'
      MAIN_NS_URI = 'http://schemas.openxmlformats.org/drawingml/2006/main'
      RELATIONSHIPS_NS_URI = 'http://schemas.openxmlformats.org/package/2006/relationships'
      IMAGE_TYPE = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/image'

      RENDER_KEY = :sablon_image_state
      RenderState = Struct.new(:images, :ids)
      private_constant :RENDER_KEY, :RenderState

      # ImageBlock and application extensions look up IDs through Image.list_ids.
      # Thread#[] is fiber-local. Restore the outer render even if an inner one fails.
      def self.with_render
        previous = Thread.current[RENDER_KEY]
        Thread.current[RENDER_KEY] = RenderState.new([], {})
        yield
      ensure
        Thread.current[RENDER_KEY] = previous
      end

      def self.render_state
        Thread.current[RENDER_KEY] ||= RenderState.new([], {})
      end

      def self.process(doc, properties, out)
        processor = new(doc, properties, out)
        processor.manipulate
      end

      def self.init
        render_state.ids = {}
      end

      def initialize(doc, properties, out)
        @doc = doc
        @properties = properties
        @out = out
      end

      def manipulate
        next_id = next_rel_id
        relationships = @doc.at_xpath('r:Relationships', r: RELATIONSHIPS_NS_URI)

        render = self.class.render_state
        render.images.each do |image|
          next_id = image.rid ||= next_id
          relationships.add_child("<Relationship Id='rId#{next_id}' Type='#{IMAGE_TYPE}' Target='media/#{image.name}'/>")
          render.ids[image.name.match(/(.*)\.[^.]+$/)[1]] = next_id
          next_id += 1
        end

        @doc
      end

      def self.add_images_to_zip!(context, zip_out)
        # Reuse the image bytes, but keep generated relationship IDs off caller objects.
        images = Sablon::Context.values_of(context, Sablon::Image::Definition).map(&:dup)
        render_state.images = images
        images.each do |image|
          zip_out.put_next_entry(File.join('word', 'media', image.name))
          zip_out.write(image.data)
        end
      end

      def self.list_ids
        current = Thread.current[RENDER_KEY]
        current ? current.ids : {}
      end

      private

      def next_rel_id
        @doc.xpath('r:Relationships/r:Relationship', 'r' => RELATIONSHIPS_NS_URI).inject(0) do |max ,n|
          id = n.attributes['Id'].to_s[3..-1].to_i
          [id, max].max
        end + 1
      end
    end
  end
end
