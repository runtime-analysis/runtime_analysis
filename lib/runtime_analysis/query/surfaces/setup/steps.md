# Set up runtime_analysis

runtime_analysis records what your objects do while your code runs, and answers questions about it
from the command line, from a coding agent and from your editor.

`ra setup` does steps 1 to 4 below for you and says what it changed. This page is the
same steps by hand, for when your project is laid out differently, and the steps it leaves to you.

If you are a coding agent following this for someone: do the steps in order, check each one worked
before the next, change only the files named here, and finish with the report in step 9.

To try the gem before changing the project, skip steps 1 to 4: after `gem install runtime_analysis`,
`ra record` runs the tests with the recorder loaded from the installed gem, and `ra record dev` the
server. They change no file git would show. Run them as `ra`, without `bundle exec`. The steps below
are for a project that records in CI or needs its own settings, and once the gem is in the bundle
`ra record` uses the project's configuration.

## On your machine

### 1. Add the gem

```sh
bundle add runtime_analysis --group "development, test"
```

### 2. Switch recording on when asked for

Recording is opt-in for each process. It has to be configured before your own code loads, because
the gem wraps methods as they are defined and does not go back for ones already defined.

In a Rails app this goes in `config/initializers/runtime_analysis.rb`. Anywhere else it goes at the
top of `spec/spec_helper.rb` or `test/test_helper.rb`, above the lines that require your code, with
`require "runtime_analysis"` before it.

```ruby
if ENV["RUNTIME_ANALYSIS_ENABLED"]
  RuntimeAnalysis.configure do |c|
    c.included = %w[app lib]
    c.recording_dir = ENV.fetch("RUNTIME_ANALYSIS_OUTPUT", "tmp/runtime_analysis")
    c.tier = ENV.fetch("RUNTIME_ANALYSIS_TIER", "raises")
  end
  RuntimeAnalysis.start!
  at_exit { RuntimeAnalysis.finish! }
end
```

`c.included` is the directories that hold your own code.

### 3. Name each test in the recording

For RSpec, near the top of `spec/spec_helper.rb`:

```ruby
require "runtime_analysis/rspec"
```

For Minitest, near the top of `test/test_helper.rb`:

```ruby
require "runtime_analysis/minitest"
```

### 4. Keep the recording out of git

Add `tmp/runtime_analysis/` to `.gitignore`, unless `tmp/` is already ignored.

### 5. Record your tests

```sh
RUNTIME_ANALYSIS_ENABLED=1 bundle exec rspec
```

Use your own test command if it is different. If the suite takes more than a few minutes, record one
directory first so there is something to look at.

`tmp/runtime_analysis` should now hold files named `run.*.json`. If it does not, the configuration in
step 2 ran after your code loaded.

### 6. Ask it something

```sh
ra verify_mock spec
ra tools
```

`verify_mock` lists the stubs whose return the real collaborator never produced. For Minitest pass
`test` instead of `spec`. `ra tools` lists everything else you can ask. The Pro tools are in the `ra`
binary, which reads the same recording: https://www.runtimeanalyz.ing says how to install it and
ask for a trial.

### 7. Connect your coding agent

The tools you can run are served over MCP, so an agent can ask them while it works:

```sh
bundle add mcp --group development
claude mcp add --scope user ra -- ra mcp
```

The second line is for Claude Code. In another agent, add `ra mcp` to its MCP
configuration as a stdio server for this project.

### 8. Mount the stats endpoint, in a Rails app that records while it serves

Skip this if recording only ever happens in tests. If you are an agent, ask before you add the route.

`RuntimeAnalysis::Web` is a Rack app. `GET /_ra/stats` says whether the process that answered is
recording, and how many calls it recorded, skipped and dropped. It holds counts and nothing that was
recorded, and it has no authentication of its own, so the work here is choosing its guard.

A mounted Rack app does not run controller filters. The guard has to be in the routes. Look for one
the app already has, in this order:

1. **Another internal tool mounted in `config/routes.rb`**, such as `Sidekiq::Web`, `Flipper::UI`,
   `PgHero::Engine`, `GoodJob::Engine` or `MissionControl::Jobs::Engine`. Mount this beside it,
   inside the same block, so it gets the same guard:

   ```ruby
   require "runtime_analysis/web"

   authenticate :user, ->(user) { user.admin? } do
     mount Sidekiq::Web, at: "/sidekiq"
     mount RuntimeAnalysis::Web, at: "/_ra"
   end
   ```

   That block is Devise's. Use whatever the app's own block is: `authenticate`, `authenticated`, a
   `constraints` object or a lambda.

2. **No tool is mounted, but the app has admins.** Find how its admin pages are protected and write
   the same check as a routes constraint.

3. **Neither.** Give it a password of its own, kept out of the code:

   ```ruby
   require "runtime_analysis/web"

   stats = Rack::Auth::Basic.new(RuntimeAnalysis::Web) do |_user, password|
     ActiveSupport::SecurityUtils.secure_compare(password, ENV.fetch("RA_STATS_PASSWORD"))
   end
   mount stats, at: "/_ra"
   ```

4. **It is only wanted on a laptop.** Mount it there and nowhere else:

   ```ruby
   mount RuntimeAnalysis::Web, at: "/_ra" if Rails.env.development?
   ```

Do not leave it open in production. If you cannot tell which guard is right, stop and ask.

Then check it. `bin/rails routes | grep _ra` shows the mount. A request with no credentials must be
refused, and one with them answers JSON that starts `{"running":`.

### 9. If you are an agent, report back

Say which files you changed, what `verify_mock` found, quoting its findings, the last line `ra tools`
printed, and that `RUNTIME_ANALYSIS_ENABLED=1` before the test command records again. If you mounted
the stats endpoint, say where and which guard it is behind.

## In your editor

`ra lsp` is a language server over stdio. It shows the classes each argument was given
and what each call returned as inline hints, the same on hover, and `verify_mock` findings as
diagnostics. "Go to type definition" opens the class of the value under the cursor, and for an
Array the class it held.

Neovim has a plugin, which ships in the gem. In it `gf` goes to that class, and `<leader>ra` opens a
menu of every tool:

```sh
ln -s "$(bundle info runtime_analysis --path)/editor/nvim" ~/.config/nvim/pack/local/start/runtime_analysis
```

Any other editor with a language server client can run `ra lsp` for Ruby files, from the
project's root. No plugin exists yet for VS Code, Vim, Sublime Text or Zed.

## In CI

Record the suite in CI the same way, by setting `RUNTIME_ANALYSIS_ENABLED=1` on the step that runs
your tests. Keep `tmp/runtime_analysis` as a build artifact if you want to look at a run afterwards.

`ra verify_mock spec` exits 1 when it finds a stub the real code never agreed with, so
it can fail a build.

The `ra` binary's `ra check --since origin/main` reports only what a change introduced. It needs
your licence key in `RUNTIME_ANALYSIS_LICENCE` in CI.

## In production

The recorder can run in any Ruby process, and a recording of real traffic answers more than a test
suite can. The controls that keep its cost down in production are planned and not built: recording
for a few minutes after a deploy, on a share of servers, then removing itself. Until they exist,
record a running app in development or on a staging server.

One part is built: a server can record only the requests that fail, and tell your error tracker
where a nil came from. It takes a few lines beside your tracker's configuration, and
[Configuration](https://www.runtimeanalyz.ing/configuration#your-error-tracker) has them for Sentry
and Honeybadger, with a prompt that has a coding agent write them for any other tracker.

To watch the recorder in a running app, mount its stats endpoint behind your own guard, which is
step 8 above.

Sharing recordings with your team is also planned. A recording is a directory of files, so for now
it travels however your files do.
