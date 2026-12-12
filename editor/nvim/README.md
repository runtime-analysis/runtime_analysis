# Runtime Analysis for Neovim

Two things, both answered from the recording under `tmp/runtime_analysis` in the project. It needs
Neovim 0.10 or later.

- A sidebar that lists what the code under the cursor is connected to by recorded calls: the methods
  that reach it and the methods it reaches. With the cursor inside a method it shows that method;
  outside any method it shows the whole file.
- Diagnostics, hover, code lens and references from `ra lsp`, the gem's language server.
- `gf` on a class, or on a value the recording saw, opens where its class is declared.

## Free and Pro

The inline types, the hover, `gf` to a class, `:RaRerun` and the `verify_mock` diagnostics on spec
files work with the gem's own `ra`. The sidebar, the call stack, the nil trail, code lens and
references ask Pro tools, which the `ra` binary answers with a licence. Without it the sidebar shows
what `ra` said.

## Install

Neovim's own packages need only a link:

```sh
ln -s /path/to/runtime_analysis/gem/editor/nvim ~/.config/nvim/pack/local/start/runtime_analysis
```

With a plugin manager, point it at this directory.

## Every tool, from one menu

`<leader>ra` or `:Ra` lists every tool with what it answers. Pick one and it asks what to ask it
about: a method, class or namespace is picked from the ones the recording holds, and a file starts
as the one you are editing. The answer opens in a window below, where `Enter` on a `file:line` goes
there and `q` closes it.

The picking is `vim.ui.select`, so it is whatever picker your editor has: Telescope, fzf-lua, snacks,
or the plain numbered list.

## How it runs `ra`

Neovim starts `ra` as a process, in the project's root. A shell function or alias called `ra` is
not there for it. So the plugin looks, in this order, for:

1. `ra` on the `PATH`, the binary. It answers every tool and hands recording to the gem.
2. `bin/ra` in the project, a binstub.

With neither it asks for `ra` by name, so that the editor says it is not installed. It never runs
`bundle exec ra`: the gem ships no `ra`, so a bundle has none to run.

`:LspLog` shows what the server said if it did not start.

## Use

`<leader>rc` or `:RaConnected` opens and closes the sidebar. Inside it:

| Key           | Does                                                 |
|---------------|------------------------------------------------------|
| `Enter`       | Opens the method under the cursor at its definition  |
| `o`           | Steps through the call stack to the method           |
| `1`, `2`, `3` | Follows that many files away                         |
| `a`           | Follows all the way                                  |
| `?`           | Shows and hides these keys in the sidebar            |
| `q`           | Closes the sidebar                                   |

`o` replaces the list with one recorded call stack, from the example or script that started it down
to the method: the route taken most often between the row and the method you are in. Each frame
sits on the line it made the next call from. Moving with `j` and `k` shows each frame in the window
beside the sidebar, the way a quickfix preview does. `Enter` opens the frame and stays there. `Esc`
puts the window back where it was and brings the list back.

## Diagnostics

A Ruby buffer in a project with a recording is attached to `ra lsp`.

A line where a method was called on nil in a recorded run carries an error that names the method the
nil came from and where that method is. That method carries a warning of its own, pointing forward
at the line that raised.

The error's related locations are the trail the nil took: each method that returned it or was handed
it. Errors and warnings are drawn beneath their line with that trail, and the code they are about is
underlined. `:RaNilTrail` puts the trail in the location list, so `:lnext` steps from the crash back
to the origin. Recording the trail needs tier 4.

Diagnostics follow the recording and the file. When a run finishes, the server reads the recording
again and the open buffers update. A crash that a later run of the same example does not repeat is
dropped. A crash recorded before its file was edited turns into a warning that says so, on the line
its code has moved to.

`:RaRerun`, or `<leader>rr`, records again the examples that reached the file you are in, by
running `ra rerun` on it. Use it after an edit: a crash you fixed goes away, and one you put back
shows up again. It runs the file as saved.

Above each recorded method, with the Pro build of `ra`, two code lenses: `9 examples · 3 app runs`
and `▶ Record again`. Put the cursor on the method's line and run `vim.lsp.codelens.run()`, mapped to
a key of your choosing, then pick one. The count puts those examples in the quickfix list. **Record
again** runs `ra rerun` on each spec file they are in. A method that ran but no example reached
shows its count alone, and running it does nothing.

```lua
require("runtime_analysis.inline").setup({
  severity = "WARN", -- the mildest severity drawn beneath the code: ERROR, WARN, INFO or HINT. false draws none.
})
```

The lines use `RuntimeAnalysisInlineError`, `RuntimeAnalysisInlineWarn`, `RuntimeAnalysisInlineInfo`
and `RuntimeAnalysisInlineHint`, which link to the `Diagnostic` groups, and the first line adds
`RuntimeAnalysisInlineTitle`, which is bold.

Set `vim.g.runtime_analysis_no_lsp = true` before the plugin loads to leave the language server off.

## Types

Beside each parameter of a method that ran in a recording, the server shows the classes its argument
was given: `def active?(input)` reads `def active?(input: String | Time)`. A question mark means it
was sometimes nil, and `bool` stands for true and false. A class in the same namespace as the method
is given without it. Recording argument classes needs tier 2.

Inside a method, an assignment and a block parameter get the same, and the signature ends with what
the method returned:

```ruby
def plan(title: String) -> String?
  lesson: Lesson? = @catalog.find(title)
  heading: String = lesson.summary
```

An Array says what it held when a run recorded that: `def titles -> Array<String>`. A block's first
parameter takes its type from there, and an Array built by `map` is worked out from what its block
returns.

A local variable is never recorded. It is typed by the recorded call it was assigned from, and
failing that by the calls it was passed to or that were made on it. Returns need tier 3.

No run records inside a Hash, or inside an Array that no method returns. For those the server
reads what the source puts in: `@paths[id] = Path.new(...)` in one method makes `@paths = {}` in
another read `@paths: ~Hash<Integer, Path> = {}`, and `@names << name` does the same for an
Array. An instance variable is read from every method of its class in the file, and a local from
its own method. A key or a value that cannot be worked out is `untyped`. A block on such a Hash
gets its parameters typed from it: `@paths.each { |id: Integer, path: Path| ... }`.

A type with a `~` in front was worked out, not observed. Only the app's own methods are recorded,
so for a call on a core class the server uses the signatures Ruby ships: a String's `downcase`
returns a String. `const_name = event.payload_type.downcase.camelize` reads `const_name: ~String`.
Where a signature says what an Array holds, the type does too: `body.split(",")` is
`~Array<String>`, and the block that goes through it gets `|part: ~String|`.

A project that declares types has them used the same way, for whatever no run recorded. The server
reads Sorbet sigs in the app's own source, the RBI files under `sorbet/rbi`, the RBS files under
`sig`, and the gems' RBS that `rbs collection install` fetched:

```ruby
sig { params(teacher: Teacher, notes: T::Array[String]).returns(T::Hash[Symbol, Integer]) }
def review(teacher, notes = [])
  name: ~String = teacher.name
  words: ~Array<String> = notes.flat_map { |note: ~String| note.split(" ") }
  others: ~Array<Lesson> = Lesson.where_title(name)
```

What a run observed comes first, and a declared type fills in where there was no run. A sig written
right above a method is not repeated in hints beside it. A declaration kept in another file, an
RBI or an RBS file, is shown: `def unsigned(count: ~Integer) -> ~Lesson?`.

Nothing of Sorbet's is loaded, since a sig is read as it is written. RBS takes the rbs gem, which
Ruby ships. When the app's bundle does not include it, the server reads the RBS with a second
Ruby started outside the bundle. The declarations are read again when a file is saved.

A method the receiver answers through `method_missing` is recorded with the name it was asked for,
so `event.payload_type` is typed as observed. A recording made before that was recorded knows only
that `method_missing` ran. For those, the `method_missing` calls on the same line stand in, and the
type carries a `~`. The popup says which it was.

Rest the cursor on a variable, a parameter or a call and a popup shows its classes with how often
each was seen, and the messages the same objects were sent afterwards, anywhere in the call tree,
with the methods that sent them. Objects are matched by the ids recorded at tier 3, and only
messages to methods the app defines are recorded, so a String shows none. `K` shows the same on
demand, and describes the method when the cursor is not on a value. `K` is only mapped when you
have no mapping of your own for it.

```lua
require("runtime_analysis.lsp").setup({
  inlay_hints = true, -- false to leave the inline types off
  code_lens = true,   -- false to leave the code lenses off
  value_popup = 500,  -- milliseconds the cursor rests before the popup shows. false for none.
  hover_key = "K",    -- false to leave the key alone
  class_key = "gf",   -- false to leave the key alone
})
```

The types are inlay hints, which Neovim draws with the `LspInlayHint` group. They are on for a
buffer attached to `ra lsp`. `<leader>rt`, or `:RaTypes`, hides them everywhere and shows them
again. The popup still works while they are hidden.

## Go to a class

`gf` goes to the class under the cursor, in a buffer attached to `ra lsp`:

| Cursor on                               | Opens                                  |
|-----------------------------------------|----------------------------------------|
| A constant, `Lesson` or `Vx::Lesson`    | Where that class or module is declared |
| A variable or parameter                 | The class the recording saw it hold    |
| A call                                  | The class the call returned            |
| Any of those holding an `Array<Lesson>` | `Lesson`                               |
| Anything else, such as a file's name    | What `gf` opened before                |

Only classes your project declares have somewhere to go, so on a String the key does what it did
before: Vim's own `gf`, or the mapping another plugin such as vim-rails gave it. `Ctrl-O` and
`Ctrl-T` come back.

When a value was seen as several of your classes, `gf` opens the one seen most and puts them all
in the location list, for `:lnext` and `:lopen`. A class opened in more than one file is listed
the same way.

A constant is found by its name in the source under `app` and `lib`, whether or not a run
reached it. Other editors get the same from the language server as "go to type definition".

## Configure

Every setting is optional. The values shown are the defaults.

```lua
require("runtime_analysis.connected").setup({
  width = 64,        -- columns
  depth = "all",     -- how many files away to follow: a number, or "all"
  debounce = 150,    -- milliseconds the cursor must rest before asking
  theme = "vivid",   -- or "scheme", see below
  heat = { warm = 100, hot = 1000 }, -- call counts at which the number at the right changes colour
  highlights = {},   -- overrides, see below
})
```

Set `vim.g.runtime_analysis_no_mappings = true` before the plugin loads to leave `<leader>rc`,
`<leader>rr` and `<leader>rt` alone, and map `<Plug>(RaConnected)`, `<Plug>(RaRerun)` and
`<Plug>(RaTypes)` yourself.

## Colours

There are two themes.

- `vivid`, the default, is the sidebar's own palette: the colours of the code samples on the website,
  which are VS Code's Dark+ and Light+, picked by `background`.
- `scheme` links every group to a standard one, so the sidebar looks like the rest of your editor.

Colour is spent where it tells you something. A method is coloured by how it is called and how its
name ends. The namespace is dimmer than the class, the directory dimmer than the file. The callers'
heading and the callees' heading differ. The call count at the right warms up as it grows.

| Group                                 | Colours                      | `vivid`, dark | `scheme`                  |
|---------------------------------------|------------------------------|---------------|---------------------------|
| `RuntimeAnalysisCallers`              | "reaches unlock_next"        | blue, bold    | `Title`                   |
| `RuntimeAnalysisCallees`              | "unlock_next reaches"        | purple, bold  | `Title`                   |
| `RuntimeAnalysisTally`                | "(3 files)"                  | green         | `Comment`                 |
| `RuntimeAnalysisNamespace`            | `Billing::` before the class | dim teal      | `Type`                    |
| `RuntimeAnalysisClass`                | the class                    | teal          | `Type`                    |
| `RuntimeAnalysisMethod`               | `#method`                    | yellow        | `Function`                |
| `RuntimeAnalysisBangMethod`           | `#method!`                   | red           | `DiagnosticWarn`          |
| `RuntimeAnalysisPredicateMethod`      | `#method?`                   | light blue    | `Boolean`                 |
| `RuntimeAnalysisClassMethod`          | `.method`                    | lilac         | `Special`                 |
| `RuntimeAnalysisClassBangMethod`      | `.method!`                   | red, bold     | `DiagnosticWarn`, in bold |
| `RuntimeAnalysisClassPredicateMethod` | `.method?`                   | light blue, bold | `Boolean`, in bold     |
| `RuntimeAnalysisDirectory`            | `app/models/`                | grey          | `Comment`                 |
| `RuntimeAnalysisFile`                 | `invoice.rb`                 | orange        | `Comment`                 |
| `RuntimeAnalysisLine`                 | `:42`                        | pale green    | `LineNr`                  |
| `RuntimeAnalysisCalls`                | a count under `heat.warm`    | grey          | `Number`                  |
| `RuntimeAnalysisCallsWarm`            | a count from `heat.warm`     | yellow        | `Number`                  |
| `RuntimeAnalysisCallsHot`             | a count from `heat.hot`      | orange, bold  | `Number`, in bold         |
| `RuntimeAnalysisMessage`              | "asking ra…" and errors      | green, italic | `Comment`                 |

Change any of them through `setup`, with anything `nvim_set_hl` accepts. These are applied over the
theme, and again whenever the colour scheme changes:

```lua
require("runtime_analysis.connected").setup({
  highlights = {
    RuntimeAnalysisMethod = { fg = "#e0af68", bold = true },
    RuntimeAnalysisFile = { link = "NonText" },
  },
})
```
