# Contributing

## Issues

Issues are welcome: a bug, a Ruby or platform the gem does not install on, a recording that looks
wrong, a question about what it recorded. For a bug, say which Ruby and operating system you are
on and what you ran. A small program that shows the problem gets it fixed soonest.

## Pull requests

This repository is published from a private one, a commit per release. Development happens there,
so `main` here changes only when a version is released and its history is a list of releases.

A pull request is read. If the change is taken, it is applied in the private repository and
arrives here with the next release, with credit to you in the changelog. It is closed here and
never merged, because a merge would be overwritten by the next release.

Open an issue before a large change, so you know whether it would be taken before you write it.

## Build and test

You need Ruby 3.2 or later, a C compiler and `make`.

```sh
bundle install
bundle exec rake    # compile the extension, then run the specs
```

`rake compile` builds the extension for the Ruby you are running, so run it again after switching
Rubies. It builds twice: once into `lib/`, which is what `gem install` makes, and once into
`spec/build/` with the hooks the specs use.

Specs sit beside the code they cover, as `*_spec.rb` under `lib/`. The slow stress specs run when
`STRESS=1` is set, as they are in CI:

```sh
STRESS=1 bundle exec rake spec
```

## Licence

The gem is source-available under the PolyForm Shield License 1.0.0. See `LICENSE.txt`.
