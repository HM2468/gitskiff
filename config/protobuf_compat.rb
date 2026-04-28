# google-protobuf 4.x removed DescriptorPool#build. The vendored gitaly gem
# still uses the old DSL. This shim re-implements it via add_serialized_file.
# Must be required BEFORE Bundler.require (i.e., before gitaly loads).
require 'google/protobuf'
require 'google/protobuf/descriptor_pb'

if !Google::Protobuf::DescriptorPool.method_defined?(:build)
  module GoogleProtobufBuildCompat
    LABEL_MAP = { optional: 1, required: 2, repeated: 3 }.freeze
    TYPE_MAP = {
      double: 1, float: 2, int64: 3, uint64: 4, int32: 5, fixed64: 6,
      fixed32: 7, bool: 8, string: 9, group: 10, message: 11, bytes: 12,
      uint32: 13, enum: 14, sfixed32: 15, sfixed64: 16, sint32: 17, sint64: 18
    }.freeze

    class EnumBuilder
      def initialize(proto)
        @proto = proto
      end

      def value(name, number)
        @proto.value << Google::Protobuf::EnumValueDescriptorProto.new(name: name.to_s, number:)
      end
    end

    class MessageBuilder
      def initialize(proto, file_proto)
        @proto = proto
        @file_proto = file_proto
      end

      def optional(name, type, number, type_name = nil) = add_field(1, name, type, number, type_name)
      def required(name, type, number, type_name = nil) = add_field(2, name, type, number, type_name)
      def repeated(name, type, number, type_name = nil) = add_field(3, name, type, number, type_name)
      def extensions_from(*); end
      def oneof(name, &block); end

      def map(name, key_type, value_type, number, type_name = nil)
        entry_name = "#{name.to_s.split('_').map { |w| w.capitalize }.join}Entry"
        entry = Google::Protobuf::DescriptorProto.new(name: entry_name)
        entry.options = Google::Protobuf::MessageOptions.new(map_entry: true)
        add_simple_field(entry, 1, :key, key_type, 1, nil)
        if value_type == :message
          add_simple_field(entry, 1, :value, :message, 2, type_name)
        else
          add_simple_field(entry, 1, :value, value_type, 2, nil)
        end
        @proto.nested_type << entry

        pkg = @file_proto.package
        qname = [ pkg, @proto.name ].reject { |s| !s || s.empty? }.join('.')
        @proto.field << Google::Protobuf::FieldDescriptorProto.new(
          name: name.to_s, number:, label: 3, type: 11,
          type_name: ".#{qname}.#{entry_name}"
        )
      end

      def add_message(name, &block)
        nested = Google::Protobuf::DescriptorProto.new(name: name.split('.').last)
        MessageBuilder.new(nested, @file_proto).instance_eval(&block) if block_given?
        @proto.nested_type << nested
      end

      def add_enum(name, &block)
        enum_proto = Google::Protobuf::EnumDescriptorProto.new(name: name.split('.').last)
        EnumBuilder.new(enum_proto).instance_eval(&block) if block_given?
        @proto.enum_type << enum_proto
      end

      private

      def add_field(label, name, type, number, type_name)
        add_simple_field(@proto, label, name, type, number, type_name)
      end

      def add_simple_field(proto, label, name, type, number, type_name)
        field = Google::Protobuf::FieldDescriptorProto.new(
          name: name.to_s,
          number:,
          label: LABEL_MAP.fetch(label, label),
          type: TYPE_MAP.fetch(type, 11)
        )
        if type_name
          tn = type_name.to_s
          field.type_name = tn.start_with?('.') ? tn : ".#{tn}"
        end
        proto.field << field
      end
    end

    class FileBuilder
      def initialize(file_proto)
        @file_proto = file_proto
        # flat list of [full_dotted_name, proto] to be organized after all adds
        @flat_messages = []
        @flat_enums = []
      end

      def add_message(full_name, &block)
        pkg = @file_proto.package
        # Strip package prefix to get the relative name (e.g. "GetBlobsRequest.RevisionPath")
        rel = pkg && !pkg.empty? && full_name.start_with?("#{pkg}.") ? full_name[(pkg.length + 1)..] : full_name
        proto = Google::Protobuf::DescriptorProto.new(name: rel.split('.').last)
        MessageBuilder.new(proto, @file_proto).instance_eval(&block) if block_given?
        @flat_messages << [ rel, proto ]
      end

      def add_enum(full_name, &block)
        pkg = @file_proto.package
        rel = pkg && !pkg.empty? && full_name.start_with?("#{pkg}.") ? full_name[(pkg.length + 1)..] : full_name
        enum_proto = Google::Protobuf::EnumDescriptorProto.new(name: rel.split('.').last)
        EnumBuilder.new(enum_proto).instance_eval(&block) if block_given?
        @flat_enums << [ rel, enum_proto ]
      end

      def finalize
        # Build a map of name -> message proto for nesting lookups
        msg_map = {}
        @flat_messages.each { |rel, proto| msg_map[rel] = proto }

        # Place each message either as top-level or as nested_type of parent
        @flat_messages.each do |rel, proto|
          parts = rel.split('.')
          if parts.size == 1
            @file_proto.message_type << proto
          else
            parent_rel = parts[0..-2].join('.')
            parent = msg_map[parent_rel]
            if parent
              # Already added as nested via add_message in MessageBuilder? No — we add all flat here
              # Only add if not already nested
              parent.nested_type << proto unless parent.nested_type.any? { |n| n.name == proto.name }
            else
              # Parent not found, add as top-level
              @file_proto.message_type << proto
            end
          end
        end

        # Place enums similarly
        @flat_enums.each do |rel, enum_proto|
          parts = rel.split('.')
          if parts.size == 1
            @file_proto.enum_type << enum_proto
          else
            parent_rel = parts[0..-2].join('.')
            parent = msg_map[parent_rel]
            if parent
              parent.enum_type << enum_proto unless parent.enum_type.any? { |e| e.name == enum_proto.name }
            else
              @file_proto.enum_type << enum_proto
            end
          end
        end
      end
    end

    class PoolBuilder
      def initialize(pool)
        @pool = pool
        @pending = []
      end

      def add_file(name, options = {}, &block)
        file_proto = Google::Protobuf::FileDescriptorProto.new(name:)
        syntax = options[:syntax]&.to_s
        file_proto.syntax = syntax if syntax
        pkg = options[:package]&.to_s || 'gitaly'
        file_proto.package = pkg
        fb = FileBuilder.new(file_proto)
        fb.instance_eval(&block) if block_given?
        fb.finalize
        @pending << file_proto
      end

      def flush
        @pending.each { |fp| @pool.add_serialized_file(fp.to_proto) }
        @pending.clear
      end
    end
  end

  class Google::Protobuf::DescriptorPool
    def build(&block)
      builder = GoogleProtobufBuildCompat::PoolBuilder.new(self)
      builder.instance_eval(&block)
      builder.flush
    end
  end
end
