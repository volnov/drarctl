module Drar
  # Reference values the CLI resolves names against.
  #
  # Printer types and filament sizes are fixed data the API also keeps in
  # code, so they are constants here instead of a request.
  module Dictionary
    # The printer type names the API uses.
    PRINTER_TYPES = %w[FDM SLA]

    # The API's printer type ids, by name.
    PRINTER_TYPE_IDS = {"FDM" => 0, "SLA" => 1}

    # The filament size names, by id.
    FILAMENT_SIZES = {2 => "3", 3 => "1.75", 4 => "n/a", 5 => "2.85"}

    # The id of a printer type name, ignoring case.
    def self.printer_type_id(name : String) : Int32?
      PRINTER_TYPE_IDS[name.upcase]?
    end

    # The name of a printer type id.
    def self.printer_type_name(id : Int32 | String) : String?
      number = id.is_a?(String) ? id.to_i32? : id
      return unless number

      PRINTER_TYPE_IDS.key_for?(number)
    end

    # The name of a filament size id.
    def self.filament_size(id : Int32 | String) : String?
      number = id.is_a?(String) ? id.to_i32? : id
      return unless number

      FILAMENT_SIZES[number]?
    end

    # The id of a filament size name, ignoring case.
    def self.filament_size_id(size : String) : Int32?
      wanted = size.downcase
      FILAMENT_SIZES.each do |id, name|
        return id if name.downcase == wanted
      end

      nil
    end
  end
end
