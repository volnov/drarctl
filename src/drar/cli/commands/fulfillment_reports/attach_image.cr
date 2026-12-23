require "../../command"

module Drar
  module CLI
    # Uploads one image for a fulfillment report.
    class FulfillmentReportsAttachImage < Command
      getter resource : String = "fulfillment-reports"
      getter action : String = "attach-image"
      getter summary : String = "Attach an image to a fulfillment report"
      getter arity : Arity = Arity::One
      getter usage_arguments : String = "<id>"

      def examples : Array(String)
        [
          "drarctl fulfillment-reports attach-image 20 --file=photo.jpg",
        ]
      end

      def setup(parser : OptionParser, flags : Flags) : Nil
        flags.on parser, "--file=PATH", "Image file to upload (required, smaller than 100 MB)"
      end

      def field_flag(field : String) : String?
        case field
        when "images", "base", "file" then "file"
        end
      end

      def run(options : Options, output : IO) : Int32
        id = id_argument(options)
        path = file_path(options)
        validate_file(path)

        json = options.client.attach_fulfillment_report_image(id, path)
        options.formatter.single output, Fields.record(Fields.unwrap(json))

        EXIT_SUCCESS
      end

      private def file_path(options : Options) : String
        raise UsageError.new("#{resource} #{action} needs --file") unless options.flags.set?("file")

        path = options.flags["file"].to_s
        raise UsageError.new("--file needs a value") if path.empty?

        path
      end

      private def validate_file(path : String) : Nil
        Client.validate_attachment_file(path, images_only: true)
      rescue ex : Drar::Error
        raise UsageError.new(ex.message)
      end
    end

    register FulfillmentReportsAttachImage.new
  end
end
