# frozen_string_literal: true

require "open3"
require "tmpdir"
require "fileutils"
require "json"

module RuntimeAnalysis
  module Query
    module Surfaces
      RSpec.describe "the Neovim plugin" do
        let(:gem_root) { Platform.gem_root }
        let(:plugin) { File.join(gem_root, "editor/nvim") }
        let(:root) { File.realpath(Dir.mktmpdir("ra-nvim")) }

        before do
          quiet = { out: Platform.discard, err: Platform.discard }
          skip "Neovim is not installed" unless system("nvim --version", **quiet)
        end

        after { FileUtils.rm_rf(root) }

        def lua(code, runtime: plugin, path: path_with(fake_ra: false))
          command = ["nvim", "--headless", "-u", "NONE", "--cmd", "set rtp^=#{runtime}",
                     "-c", "lua #{code}", "-c", "qa!"]
          Open3.capture3({ "PATH" => path }, *command).first
        end

        def path_with(fake_ra: false)
          bin = File.join(root, "path")
          FileUtils.mkdir_p(bin)
          if fake_ra
            File.write(File.join(bin, "ra"), "#!/bin/sh\n")
            File.chmod(0o755, File.join(bin, "ra"))
          end
          [bin, File.dirname(`which nvim`.strip), "/usr/bin", "/bin"].join(Platform.search_path_separator)
        end

        def ra_for(project, runtime: plugin, path: path_with(fake_ra: false))
          JSON.parse(lua(%(io.write(vim.json.encode(require("runtime_analysis.project").ra(#{project.to_json})))),
                         runtime: runtime, path: path))
        end

        def file(path, text = "")
          FileUtils.mkdir_p(File.dirname(File.join(root, path)))
          File.write(File.join(root, path), text)
        end

        describe "wrapping a message to the sidebar's width" do
          let(:notice) do
            "whats_connected is a Pro tool. The ra binary answers it. " \
              "Install it from https://dl.runtimeanalyz.ing"
          end

          def wrapped(text, width)
            wrap = "require('runtime_analysis.text').wrap(#{text.to_json}, #{width})"
            JSON.parse(lua("io.write(vim.json.encode(#{wrap}))"))
          end

          it "breaks between words so every line fits, and loses none of them" do
            lines = wrapped(notice, 40)

            expect(lines.map(&:size)).to all(be <= 40)
            expect(lines.join(" ")).to eq notice
            expect(lines.size).to eq 3
          end

          it "leaves a message that fits on one line" do
            expect(wrapped("nothing recorded here", 40)).to eq ["nothing recorded here"]
          end

          it "keeps a word longer than the width whole, on a line of its own, so a link can be copied" do
            expect(wrapped(notice, 20)).to include("https://dl.runtimeanalyz.ing")
          end

          it "fills the lines as full as they go" do
            expect(wrapped("aa bb cc dd", 5)).to eq ["aa bb", "cc dd"]
          end
        end

        describe "the menu of tools, in the shape `ra tools --json` prints" do
          let(:tools) do
            [{ name: "what_calls", description: "Every caller of a method.", pro: false,
               argument: { name: "method", required: true, completes: "methods" } },
             { name: "dead_api", description: "Public methods with no caller.", pro: true,
               argument: { name: "path", required: true, completes: "files" } },
             { name: "where_nil_comes_from", description: "Methods that returned nil.", pro: false,
               argument: { name: "method", required: false, completes: "methods" } },
             { name: "refactor", description: "What moving these would break.", pro: true,
               argument: { name: "messages", required: true, completes: "" } },
             { name: "break_cycle", description: "Dependency cycles.", pro: true, argument: nil }]
          end

          before do
            file("tmp/runtime_analysis/run.1.json", "{}")
            file("app/shelf.rb", "class Shelf\nend\n")
            file("tools.json", JSON.generate(tools))
            file("bin/ra", <<~SH)
              #!/bin/sh
              case "$1 $2" in
                "tools --json") cat "#{root}/tools.json" ;;
                "completion methods") printf 'Shelf#load\t3 calls\nShelf#count\t1 call\n' ;;
                *) echo "asked: $*" ;;
              esac
            SH
            File.chmod(0o755, File.join(root, "bin/ra"))
          end

          def menu(pick)
            script = File.join(root, "menu.lua")
            File.write(script, <<~'LUA'.sub("PICKED", pick))
              vim.ui.select = function(items, opts, choose)
                local labels = {}
                for _, item in ipairs(items) do table.insert(labels, opts.format_item(item)) end
                io.write("OFFERED " .. opts.prompt .. "\n" .. table.concat(labels, "\n") .. "\n")
                for _, item in ipairs(items) do
                  if item.name == "PICKED" then return choose(item) end
                end
                choose(items[1])
              end
              vim.ui.input = function(opts, enter)
                io.write("TYPED " .. opts.prompt .. opts.default .. "\n")
                enter(opts.default)
              end
              require("runtime_analysis.menu").open()
              vim.wait(5000, function() return vim.bo.filetype == "runtime_analysis" end, 20)
              io.write("WINDOW " .. vim.fn.getcwd() .. "\n" .. table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"))
            LUA
            command = ["nvim", "--headless", "-u", "NONE", "--cmd", "set rtp^=#{plugin}",
                       "-c", "edit #{root}/app/shelf.rb", "-c", "luafile #{script}", "-c", "qa!"]
            Open3.capture3({ "PATH" => path_with(fake_ra: false) }, *command).first
          end

          it "offers every tool with what it answers" do
            offered = menu("break_cycle")

            expect(offered).to include("OFFERED Ask the recording\n")
            expect(offered).to match(/^what_calls {15}Every caller of a method\.$/)
            expect(offered).to match(/^dead_api {17}Public methods with no caller\. \(Pro\)$/)
          end

          it "asks a tool that takes nothing straight away, and shows the answer in a window in the project" do
            expect(menu("break_cycle")).to end_with("WINDOW #{root}\nasked: break_cycle")
          end

          it "offers the recorded methods for a tool that asks about one, and asks about the one picked" do
            answered = menu("what_calls")

            expect(answered)
              .to include("OFFERED what_calls: method\nShelf#load  3 calls\nShelf#count  1 call\n")
            expect(answered).to end_with("asked: what_calls Shelf#load")
          end

          it "offers everything recorded first when the tool can be asked about nothing in particular" do
            answered = menu("where_nil_comes_from")

            expect(answered)
              .to include("OFFERED where_nil_comes_from: method\n  everything recorded\nShelf#load  3 calls\n")
            expect(answered).to end_with("asked: where_nil_comes_from")
          end

          it "asks for what only the person can say with nothing typed in for them" do
            answered = menu("refactor")

            expect(answered).to include("TYPED refactor messages: \n")
            expect(answered).to end_with("asked: refactor")
          end

          it "starts a tool that takes a file with the file being edited" do
            answered = menu("dead_api")

            expect(answered).to include("TYPED dead_api path: app/shelf.rb\n")
            expect(answered).to end_with("asked: dead_api app/shelf.rb")
          end
        end

        describe "gf, which goes to the class under the cursor" do
          before do
            file("app/shelf.rb", "class Shelf\n  def books = Book.all # see app/pamphlet.rb\nend\n")
            file("app/book.rb", "module Library\n  class Book\n  end\nend\n")
            file("app/pamphlet.rb", "class Pamphlet\nend\n")
          end

          def place(path, line)
            at = { line: line, character: 0 }
            { uri: "file://#{root}/#{path}", range: { start: at, end: at } }
          end

          def press_on(word, places, first: "")
            script = File.join(root, "press.lua")
            File.write(script, <<~LUA)
              local client = { offset_encoding = "utf-16" }
              function client:request(method, params, answer)
                io.write("ASKED " .. method .. " " .. params.position.line .. ":" .. params.position.character .. "\\n")
                answer(nil, vim.json.decode([==[#{JSON.generate(places)}]==]))
              end
              vim.lsp.get_clients = function() return { client } end
              #{first}
              require("runtime_analysis.go_to_class").enable(0, "gf")
              vim.fn.search(#{word.to_json})
              vim.api.nvim_feedkeys("gf", "mx", false)
              io.write("AT " .. vim.fn.expand("%:.") .. ":" .. vim.fn.line(".") .. "\\n")
              io.write("LISTED " .. #vim.fn.getloclist(0) .. "\\n")
              io.write("OTHER " .. tostring(vim.g.other) .. "\\n")
            LUA
            command = ["nvim", "--headless", "-u", "NONE", "--cmd", "set rtp^=#{plugin}",
                       "-c", "edit app/shelf.rb", "-c", "luafile #{script}", "-c", "qa!"]
            Open3.capture3(*command, chdir: root).first
          end

          it "asks the language server for the class at the cursor, and opens where it is declared" do
            went = press_on("Book", [place("app/book.rb", 1)])

            expect(went).to include("ASKED textDocument/typeDefinition 1:14\n", "AT app/book.rb:2\n", "LISTED 0\n")
          end

          it "opens the first of several classes, and lists them all for :lnext" do
            expect(press_on("books", [place("app/book.rb", 1), place("app/pamphlet.rb", 0)]))
              .to include("AT app/book.rb:2\n", "LISTED 2\n")
          end

          it "opens the file named under the cursor, as gf always did, when no class is known there" do
            expect(press_on("pamphlet", [])).to include("AT app/pamphlet.rb:1\n")
          end

          it "hands the key back to a mapping that had it before, when no class is known there" do
            mapped = 'vim.cmd([[nnoremap <Plug>Other :let g:other = "ran"<CR>]]) ' \
                     'vim.cmd("nmap <buffer> gf <Plug>Other")'

            expect(press_on("pamphlet", [], first: mapped)).to include("AT app/shelf.rb:2\n", "OTHER ran\n")
          end

          it "hands the key back to a mapping written in Lua" do
            mapped = 'vim.keymap.set("n", "gf", function() vim.g.other = "lua ran" end, { buffer = 0 })'

            expect(press_on("pamphlet", [], first: mapped)).to include("OTHER lua ran\n")
          end

          it "takes the key once, however often the language server attaches" do
            again = 'require("runtime_analysis.go_to_class").enable(0, "gf")'

            expect(press_on("pamphlet", [], first: again)).to include("AT app/pamphlet.rb:1\n")
          end
        end

        describe "the code lenses ra lsp sends over a method" do
          before do
            file("tmp/runtime_analysis/run.1.json", "{}")
            file("app/shelf.rb", "class Shelf\n  def load = 1\nend\n")
            file("spec/shelf_spec.rb", "\n\nit\n")
            file("bin/ra", "#!/bin/sh\necho \"$*\" >> #{root}/asked\necho '3 examples, 0 failures'\n")
            File.chmod(0o755, File.join(root, "bin/ra"))
          end

          def click(command, arguments, notices: 0)
            script = File.join(root, "click.lua")
            File.write(script, <<~LUA)
              require("runtime_analysis.lens")
              local said = {}
              vim.notify = function(message) table.insert(said, message) end
              vim.lsp.commands[#{command.to_json}]({ arguments = vim.json.decode([==[#{JSON.generate(arguments)}]==]) },
                                                  { bufnr = vim.api.nvim_get_current_buf() })
              vim.wait(5000, function() return #said >= #{notices} end, 20)
              local listed = {}
              for _, item in ipairs(vim.fn.getqflist()) do
                table.insert(listed, vim.fn.bufname(item.bufnr) .. ":" .. item.lnum)
              end
              io.write("LISTED " .. table.concat(listed, " ") .. "\\n")
              io.write("WINDOW " .. vim.bo.buftype .. "\\n")
              io.write("SAID " .. table.concat(said, " | ") .. "\\n")
            LUA
            command = ["nvim", "--headless", "-u", "NONE", "--cmd", "set rtp^=#{plugin}",
                       "-c", "edit app/shelf.rb", "-c", "luafile #{script}", "-c", "qa!"]
            Open3.capture3({ "PATH" => path_with(fake_ra: false) }, *command, chdir: root).first
          end

          def asked = File.exist?(File.join(root, "asked")) ? File.read(File.join(root, "asked")) : ""

          it "lists the examples the count lens names in the quickfix list, and opens it" do
            at = { line: 2, character: 0 }
            example = { uri: "file://#{root}/spec/shelf_spec.rb", range: { start: at, end: at } }

            method = ["file://#{root}/app/shelf.rb", { line: 1, character: 0 }]
            clicked = click("runtime_analysis.showExamples", [*method, [example]])

            expect(clicked).to include("LISTED spec/shelf_spec.rb:3\n", "WINDOW quickfix\n")
          end

          it "records again each spec file the Record again lens names, once" do
            ids = ["./spec/shelf_spec.rb:3", "spec/shelf_spec.rb[1:2]", "spec/a_spec.rb:9"]
            clicked = click("runtime_analysis.runSpecs", ids, notices: 3)

            expect(asked).to eq "rerun spec/shelf_spec.rb\nrerun spec/a_spec.rb\n"
            expect(clicked).to include("ra: recording 2 spec files", "ra: 3 examples, 0 failures")
          end

          it "does nothing, and says nothing, when Neovim 0.10 runs the count of a method no example reached" do
            clicked = click("", [])

            expect(clicked).to include("LISTED \n", "WINDOW \n", "SAID \n")
            expect(asked).to eq ""
          end
        end

        describe "finding ra for a project" do
          it "runs the ra binary on PATH first, whatever the project holds" do
            file("bin/ra", "#!/bin/sh\n")
            File.chmod(0o755, File.join(root, "bin/ra"))
            file("Gemfile.lock", "    runtime_analysis (0.0.1)\n")

            expect(ra_for(root, path: path_with(fake_ra: true))).to eq ["ra"]
          end

          it "uses the project's own binstub when no ra is on PATH" do
            file("bin/ra", "#!/bin/sh\n")
            File.chmod(0o755, File.join(root, "bin/ra"))
            file("Gemfile.lock", "    runtime_analysis (0.0.1)\n")

            expect(ra_for(root)).to eq [File.join(root, "bin/ra")]
          end

          it "never runs it through the project's bundle, even one that holds the gem" do
            file("Gemfile.lock",
                 "PATH\n  remote: ../gem\n  specs:\n    runtime_analysis (0.0.1)\n      prism (>= 1.0)\n")

            expect(ra_for(root)).to eq ["ra"]
          end

          it "asks for ra by name when there is nothing else, so the editor says it is not installed" do
            file("Gemfile.lock", "GEM\n  specs:\n    rake (13.0.0)\n")

            expect(ra_for(root)).to eq ["ra"]
          end
        end
      end
    end
  end
end
