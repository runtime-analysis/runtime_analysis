# frozen_string_literal: true

require "json"
require "runtime_analysis/recording"
require "runtime_analysis/errors"

module RuntimeAnalysis
  module Trace
    class NilOrigin
      class Index
        VERSION = 1
        BYTES = 4 << 20
        DEFAULT_PATH = "config/runtime_analysis/nil_index.json"
        EMPTY = { "models" => {}, "writes" => {}, "returns" => {}, "files" => {}, "sites" => {} }.freeze

        MODEL_KEYS = %w[table columns].freeze
        ASSOCIATION_KEYS = %w[kind model key].freeze
        WRITE_KEYS = %w[file line how].freeze
        RETURN_KEYS = %w[file line kind says].freeze
        SITE_KEYS = %w[called kind file line says].freeze

        def self.load(path, root: Dir.pwd, revision: nil)
          new(Read.new(path).contents, root, revision)
        rescue Refused => e
          refused(e)
        end

        def self.refused(why) = new(EMPTY, nil, nil, "none: #{why}")

        def self.configured(configuration)
          load(configuration.nil_index || DEFAULT_PATH, revision: configuration.revision)
        end

        class Refused < StandardError; end

        class Read
          def initialize(path)
            @path = path
            @name = File.basename(path)
          end

          def contents
            raise Refused, "run `ra nil_index` to build #{@name}" unless File.file?(@path)
            raise Refused, "#{@name} is larger than #{BYTES} bytes" if File.size(@path) > BYTES

            known(parsed)
          end

          private

          def parsed
            JSON.parse(File.read(@path))
          rescue Errors.unreadable_json
            raise Refused, "#{@name} does not read as JSON"
          end

          def known(contents)
            version = contents["version"] if contents.instance_of?(Hash)
            return contents if version == VERSION

            raise Refused, "#{@name} is of version #{version}, and this recorder reads #{VERSION}"
          end
        end

        def initialize(contents, root, revision, refusal = nil)
          @contents = contents
          @root = root
          @revision = revision
          @refusal = refusal
          @fresh = {}
        end

        def model(name) = whole([part("models")[name]], MODEL_KEYS).first

        def association(model, name) = whole([part("models").dig(model, "assocs", name)], ASSOCIATION_KEYS).first

        def model_named(word)
          names = part("models").keys
          ended = names.select { |name| name.end_with?("::#{word}") }
          names.include?(word) ? word : (ended.first if ended.size == 1)
        end

        def models_with(name)
          part("models").select { |_model, facts| facts && named?(facts, name) }.keys.sort
        end

        def writers(model, column)
          whole(part("writes").dig(model, column), WRITE_KEYS).select { |site| fresh?(site.fetch("file")) }
        end

        def returns(identity)
          whole(part("returns")[identity], RETURN_KEYS).select { |found| fresh?(found.fetch("file")) }
        end

        def sites(file, line, called)
          file = relative(file)
          found = whole(part("sites")["#{file}:#{line}"], SITE_KEYS)
          found.select { |site| site.fetch("called") == called && fresh?(file) }
        end

        def relative(file) = file.delete_prefix("#{@root}/")

        def stale_files = @fresh.reject { |_file, fresh| fresh }.keys

        def status
          return @refusal if @refusal

          built = @contents["commit"].to_s
          running = @revision || Revision.of(@root) or return "#{built}, running commit not known"
          same?(built, running) ? built : "stale: built from #{built}, running #{running}"
        end

        private

        def part(name) = @contents[name] || {}

        def whole(entries, keys)
          entries.to_a.select { |entry| entry && keys.all? { |key| entry.key?(key) } }
        end

        def named?(facts, name)
          %w[columns assocs].any? { |part| facts[part]&.key?(name) }
        end

        def same?(built, running)
          !built.empty? && (built.start_with?(running) || running.start_with?(built))
        end

        def fresh?(file)
          @fresh[file] = unchanged?(file)
        end

        def unchanged?(file)
          indexed = part("files")[file] or return true
          text = File.binread(File.join(@root, file))
          Recording.blob_id(text) == indexed
        rescue SystemCallError
          false
        end

        module Revision
          module_function

          def of(root)
            read(root, "REVISION") || head(root)
          end

          def head(root)
            head = read(root, ".git/HEAD") or return nil
            ref = head.delete_prefix("ref: ")
            ref == head ? head : read(root, File.join(".git", ref))
          end

          def read(root, file)
            text = File.read(File.join(root, file)).rstrip
            text unless text.empty?
          rescue SystemCallError
            nil
          end
        end
      end
    end
  end
end
