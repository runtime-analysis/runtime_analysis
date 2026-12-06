# frozen_string_literal: true

require_relative "objects"
require_relative "weighed"
require_relative "told"
require_relative "beyond"

module RuntimeAnalysis
  module Trace
    class NilOrigin
      class Provenance
        Read = Struct.new(:object, :klass, :ivar, :kind, :tree, :step, :file)
        Never = Struct.new(:built)

        World = Struct.new(:tree, :objects, :paths, :index, :built, :given, :entry, :root)

        def self.world(*fields) = World.new(*fields)
        def self.never?(ending) = ending.instance_of?(Never)

        def initialize(world, told)
          @world = world
          @told = told
        end

        def of(node, hops, raised)
          start
          call = hops.reverse.find { |kind, _| kind == :returned }&.last
          read = call ? read_by(call) : read_at(node, raised)
          read ? held(read).merge(from_request(read)) : from_elsewhere(node, hops, call, raised)
        end

        private

        def start
          @source = Source.new
          @assigning = {}
          @beyond = Beyond.new(@world, @source)
        end

        def held(read)
          read.kind == ROW_UNWIND ? { held_in: read.ivar } : {}
        end

        def from_request(read)
          sets, ending = follow(read)
          return @told.ended(read, ending, @source) if sets.empty?

          @told.set(sets, ending).merge(@beyond.behind(sets.last.last))
        end

        def from_elsewhere(node, hops, call, raised)
          call || hops.empty? ? @beyond.of(node, call, raised) : @beyond.received(hops.last.last)
        end

        def read_at(node, raised)
          kind, ivar = @source.receiver_at(*raised)
          return unless kind == :ivar

          klass, _name, file = frame(node)
          Read.new(node.receiver, klass, ivar, ROW_UNWIND, node.tree, node.step, file)
        end

        def read_by(call)
          klass, name, file, line = frame(call)
          ivar = @source.read_by(file, line, name)
          Read.new(call.receiver, klass, ivar, ROW_CALL, call.tree, call.step, file) if ivar
        end

        def follow(read, sets = [])
          found = settle(read)
          return [sets, found] unless Weighed.set?(found)

          sets << [read, found]
          handed = handed_on(found) if sets.size < NilOrigin.hops
          handed ? follow(handed, sets) : [sets]
        end

        def settle(read)
          calls = calls_before(read)
          met = []
          last = calls.find { |made| ends?(weigh(made, read.ivar), met) }
          last ? close(met, weigh(last, read.ivar)) : open_ended(met, read, calls)
        end

        def calls_before(read)
          @world.objects.calls_on(read.object, read.kind, read.tree, read.step).reverse
        end

        def open_ended(met, read, calls)
          met.empty? ? unset(read, calls) : met
        end

        def ends?(weighed, met)
          return true if weighed.last?

          met.concat(weighed.candidates)
          false
        end

        def weigh(made, ivar)
          assigned = (@assigning[ivar] ||= {})[made.path] ||= assigning(made.path, ivar)
          Weighed.new(made, @world.paths.frame_of(made.path), assigned)
        end

        def assigning(path, ivar)
          _klass, name, file, line = @world.paths.frame_of(path)
          @source.assigned_in(file, line, name).select { |found| found.ivar == ivar }
        end

        def close(met, weighed)
          set = weighed.set
          return set if set && met.empty?

          met.concat(set ? [set] : weighed.unsure)
          met unless met.empty?
        end

        def unset(read, calls)
          built = calls.reverse.find { |made| @world.paths.frame_of(made.path).fetch(1) == :initialize }
          built ? Never.new(built) : lived(@world.built.call(read.klass))
        end

        def lived(life)
          life == :recorded ? (:not_built if @world.objects.whole?) : life
        end

        def handed_on(set)
          returned = @beyond.returned_to(set) or return nil
          read_by(returned)
        end

        def frame(call) = @world.paths.frame_of(call.path)
      end
    end
  end
end
